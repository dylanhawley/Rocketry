package main

import (
	"context"
	"errors"
	"io"
	"mime"
	"mime/quotedprintable"
	"net/http"
	"net/http/httptest"
	"net/mail"
	"strings"
	"testing"
	"time"
)

func TestFeedbackIsCheckedAndLimited(t *testing.T) {
	store := newStore(t)
	clock := now
	handler := (&API{store: store, now: func() time.Time { return clock }}).Handler()
	post := func(body, address string) int {
		request := httptest.NewRequest("POST", "/v1/feedback", strings.NewReader(body))
		request.Header.Set("CF-Connecting-IP", address)
		recorder := httptest.NewRecorder()
		handler.ServeHTTP(recorder, request)
		return recorder.Code
	}

	bad := []string{
		`{`,
		`{"kind":"praise","message":"hi"}`,
		`{"kind":"bug","message":" \n "}`,
		`{"kind":"bug","message":"` + strings.Repeat("é", maxFeedbackMessage+1) + `"}`,
		`{"kind":"bug","message":"hi","email":"not an address"}`,
		`{"kind":"bug","message":"hi","email":"A <a@example.com>"}`,
		`{"kind":"bug","message":"hi","email":"a@example.com\r\nBcc: b@example.com"}`,
		`{"kind":"bug","message":"hi","device":"x\ny"}`,
	}
	for _, body := range bad {
		if code := post(body, "192.0.2.1"); code != http.StatusBadRequest {
			t.Errorf("%.80s: %d", body, code)
		}
	}

	good := `{"kind":"bug","message":"hi"}`
	for i := range feedbackPerSender {
		if code := post(good, "2001:db8::"+string(rune('1'+i%9))); code != http.StatusNoContent {
			t.Fatalf("message %d: %d", i, code)
		}
	}
	if code := post(good, "2001:db8::ffff"); code != http.StatusTooManyRequests {
		t.Errorf("one too many from a network: %d", code)
	}
	if code := post(good, "192.0.2.1"); code != http.StatusNoContent {
		t.Errorf("another sender: %d", code)
	}
	clock = now.Add(feedbackPeriod)
	if code := post(good, "2001:db8::1"); code != http.StatusNoContent {
		t.Errorf("the next day: %d", code)
	}
	if waiting, err := store.WaitingFeedback(); err != nil || len(waiting) != feedbackPerSender+2 {
		t.Errorf("%d waiting, error %v", len(waiting), err)
	}
}

func TestFeedbackStopsWhenFull(t *testing.T) {
	store := newStore(t)
	for range maxFeedbackWaiting {
		if err := store.AddFeedback(Feedback{Kind: "bug", Message: "hi"}, now); err != nil {
			t.Fatal(err)
		}
	}
	if err := store.AddFeedback(Feedback{Kind: "bug", Message: "hi"}, now); !errors.Is(err, errFeedbackFull) {
		t.Errorf("error %v", err)
	}
}

func TestMailerSendsOnceAndRetries(t *testing.T) {
	store := newStore(t)
	message := "Crème brûlée crashes\r\nBcc: x@example.com\n.\n" + strings.Repeat("long ", 50)
	for _, f := range []Feedback{
		{Kind: "bug", Message: message, Email: "fan@example.com", AppVersion: "1.2.0 (13)", System: "iOS 26.2", Device: "iPhone18,1"},
		{Kind: "feature", Message: "More rockets"},
	} {
		if err := store.AddFeedback(f, now); err != nil {
			t.Fatal(err)
		}
	}

	var sent []*mail.Message
	failing := true
	mailer := &Mailer{store: store, from: "me@example.com", to: "dev@example.com", send: func(_ context.Context, raw []byte) error {
		if failing {
			failing = false
			return errors.New("refused")
		}
		parsed, err := mail.ReadMessage(strings.NewReader(string(raw)))
		if err != nil {
			t.Fatal(err)
		}
		sent = append(sent, parsed)
		return nil
	}}
	if err := mailer.sendWaiting(context.Background()); err == nil {
		t.Fatal("a refused email is an error")
	}
	for range 2 {
		if err := mailer.sendWaiting(context.Background()); err != nil {
			t.Fatal(err)
		}
	}
	if len(sent) != 2 {
		t.Fatalf("%d emails", len(sent))
	}
	if waiting, _ := store.WaitingFeedback(); len(waiting) != 0 {
		t.Errorf("%d still waiting", len(waiting))
	}

	// The refused one goes last.
	feature, bug := sent[0], sent[1]
	if got := feature.Header.Get("Subject"); got != "[Rocketry] Feature request: More rockets" || feature.Header.Get("Reply-To") != "" {
		t.Errorf("feature request: %q, %v", got, feature.Header)
	}
	subject, err := new(mime.WordDecoder).DecodeHeader(bug.Header.Get("Subject"))
	if err != nil || subject != "[Rocketry] Bug report: Crème brûlée crashes" {
		t.Errorf("subject %q, error %v", subject, err)
	}
	if bug.Header.Get("Reply-To") != "<fan@example.com>" || bug.Header.Get("Bcc") != "" {
		t.Errorf("headers: %v", bug.Header)
	}
	body, err := io.ReadAll(quotedprintable.NewReader(bug.Body))
	if err != nil {
		t.Fatal(err)
	}
	for _, part := range []string{"Bcc: x@example.com", "Rocketry: 1.2.0 (13)", "System: iOS 26.2", "Device: iPhone18,1", "answer fan@example.com"} {
		if !strings.Contains(string(body), part) {
			t.Errorf("the email lacks %q: %s", part, body)
		}
	}
}
