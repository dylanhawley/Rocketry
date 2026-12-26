package main

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"time"
)

const (
	// maxAge is how old the launches may be before the API stops serving them.
	// The app then asks Launch Library itself.
	maxAge = 2 * time.Hour
	// healthyAge is how old they may be before /health reports a problem.
	healthyAge = time.Hour
)

// API serves the saved launches, signs phones up for notifications and takes feedback.
type API struct {
	store *Store
	now   func() time.Time
	// mailer sends feedback on. It is nil without a mail account.
	mailer        *Mailer
	feedbackLimit feedbackLimit
}

func (a *API) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /v1/launches", a.launches)
	mux.HandleFunc("GET /v1/launches/{id}", a.launch)
	mux.HandleFunc("PUT /v1/devices", a.device)
	mux.HandleFunc("POST /v1/feedback", a.feedback)
	mux.HandleFunc("GET /health", a.health)
	return mux
}

func (a *API) launches(w http.ResponseWriter, r *http.Request) {
	if !a.fresh(w) {
		return
	}
	launches, err := a.store.Launches(a.now())
	if err != nil {
		fail(w, err)
		return
	}
	for i := range launches {
		launches[i] = launches[i].summary()
	}
	body, err := json.Marshal(map[string]any{"results": launches})
	if err != nil {
		fail(w, err)
		return
	}
	send(w, r, body)
}

func (a *API) launch(w http.ResponseWriter, r *http.Request) {
	if !a.fresh(w) {
		return
	}
	launch, err := a.store.Launch(r.PathValue("id"))
	if err != nil {
		fail(w, err)
		return
	}
	if launch == nil {
		sendError(w, http.StatusNotFound, "no such launch")
		return
	}
	body, err := launch.MarshalDetail()
	if err != nil {
		fail(w, err)
		return
	}
	send(w, r, body)
}

// device replaces what a phone is signed up for. A phone that follows no launches is forgotten.
func (a *API) device(w http.ResponseWriter, r *http.Request) {
	var device Device
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxDeviceBody)).Decode(&device); err != nil {
		sendError(w, http.StatusBadRequest, "unreadable request")
		return
	}
	if err := device.validate(); err != nil {
		sendError(w, http.StatusBadRequest, err.Error())
		return
	}
	switch err := a.store.SaveDevice(device); {
	case errors.Is(err, errFull):
		sendError(w, http.StatusServiceUnavailable, err.Error())
	case err != nil:
		fail(w, err)
	default:
		w.Header().Set("Cache-Control", "no-store")
		w.WriteHeader(http.StatusNoContent)
	}
}

// feedback keeps what someone wrote in the feedback form, for the mailer to send on.
func (a *API) feedback(w http.ResponseWriter, r *http.Request) {
	var feedback Feedback
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxFeedbackBody)).Decode(&feedback); err != nil {
		sendError(w, http.StatusBadRequest, "unreadable request")
		return
	}
	if err := feedback.validate(); err != nil {
		sendError(w, http.StatusBadRequest, err.Error())
		return
	}
	if !a.feedbackLimit.allow(senderOf(r), a.now()) {
		sendError(w, http.StatusTooManyRequests, "too much feedback today")
		return
	}
	switch err := a.store.AddFeedback(feedback, a.now()); {
	case errors.Is(err, errFeedbackFull):
		sendError(w, http.StatusServiceUnavailable, err.Error())
	case err != nil:
		fail(w, err)
	default:
		a.mailer.Wake()
		w.Header().Set("Cache-Control", "no-store")
		w.WriteHeader(http.StatusNoContent)
	}
}

func (a *API) health(w http.ResponseWriter, _ *http.Request) {
	last, err := a.store.LastSuccess()
	if err != nil {
		fail(w, err)
		return
	}
	status := struct {
		OK          bool    `json:"ok"`
		LastSuccess *string `json:"last_success"`
	}{OK: a.now().Sub(last) <= healthyAge}
	if !last.IsZero() {
		text := last.UTC().Format(time.RFC3339)
		status.LastSuccess = &text
	}
	code := http.StatusOK
	if !status.OK {
		code = http.StatusServiceUnavailable
	}
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(code)
	json.NewEncoder(w).Encode(status)
}

// fresh reports whether the launches are recent enough to serve, and answers the request if not.
func (a *API) fresh(w http.ResponseWriter) bool {
	last, err := a.store.LastSuccess()
	if err != nil {
		fail(w, err)
		return false
	}
	if a.now().Sub(last) > maxAge {
		w.Header().Set("Retry-After", strconv.Itoa(int(pollInterval.Seconds())))
		sendError(w, http.StatusServiceUnavailable, "launches are out of date")
		return false
	}
	return true
}

func send(w http.ResponseWriter, r *http.Request, body []byte) {
	sum := sha256.Sum256(body)
	tag := `"` + hex.EncodeToString(sum[:16]) + `"`
	w.Header().Set("ETag", tag)
	w.Header().Set("Cache-Control", "public, max-age=60")
	// A proxy that compresses the response marks the tag as weak.
	for _, candidate := range strings.Split(r.Header.Get("If-None-Match"), ",") {
		if strings.TrimPrefix(strings.TrimSpace(candidate), "W/") == tag {
			w.WriteHeader(http.StatusNotModified)
			return
		}
	}
	w.Header().Set("Content-Type", "application/json")
	w.Write(body)
}

func sendError(w http.ResponseWriter, code int, message string) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(code)
	json.NewEncoder(w).Encode(map[string]string{"error": message})
}

func fail(w http.ResponseWriter, err error) {
	slog.Error("request failed", "error", err)
	sendError(w, http.StatusInternalServerError, "internal error")
}
