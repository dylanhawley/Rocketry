package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

var now = time.Date(2026, 12, 26, 12, 0, 0, 0, time.UTC)

func newStore(t *testing.T) *Store {
	t.Helper()
	store, err := openStore(filepath.Join(t.TempDir(), "test.db"))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { store.Close() })
	return store
}

func ptr[T any](value T) *T { return &value }

func launch(id string, net time.Time) Launch {
	return Launch{
		ID: id, Name: "Rocket | " + id, Net: net.Format(time.RFC3339), LastUpdated: now.Format(time.RFC3339),
		Status: &Abbrev{"Go"}, NetPrecision: &Abbrev{"MIN"}, LaunchServiceProvider: &Named{"Provider"},
		Rocket: &Rocket{}, Pad: &Pad{}, WebcastLive: ptr(false),
	}
}

func save(t *testing.T, store *Store, at time.Time, page Page) []Change {
	t.Helper()
	changes, err := store.Save(page, at)
	if err != nil {
		t.Fatal(err)
	}
	return changes
}

func TestSaveRecordsChanges(t *testing.T) {
	store := newStore(t)
	a := launch("a", now.Add(time.Hour))
	if changes := save(t, store, now, Page{Launches: []Launch{a}}); len(changes) != 0 {
		t.Fatalf("a new launch is not a change: %v", changes)
	}
	a.Net = now.Add(2 * time.Hour).Format(time.RFC3339)
	a.Status = &Abbrev{"Hold"}
	a.WebcastLive = ptr(true)
	changes := save(t, store, now, Page{Launches: []Launch{a}})
	var fields []string
	for _, c := range changes {
		fields = append(fields, c.Field)
	}
	if got := strings.Join(fields, " "); got != "net status webcast_live" {
		t.Fatalf("changed fields: %q", got)
	}
	if changes := save(t, store, now, Page{Launches: []Launch{a}}); len(changes) != 0 {
		t.Fatalf("nothing changed, got %v", changes)
	}
}

func TestSaveRemovesWithdrawnLaunches(t *testing.T) {
	a, b, c := launch("a", now.Add(time.Hour)), launch("b", now.Add(2*time.Hour)), launch("c", now.Add(3*time.Hour))
	tests := []struct {
		name    string
		page    Page
		at      time.Time
		changes int
		left    int
	}{
		{"missing between others", Page{Launches: []Launch{a, c}}, now, 1, 2},
		{"missing but one was skipped", Page{Launches: []Launch{a, c}, Skipped: 1}, now, 0, 3},
		{"past the end of the page", Page{Launches: []Launch{a, b}}, now, 0, 3},
		{"older than the history", Page{Launches: []Launch{c}}, now.Add(historyPeriod + 150*time.Minute), 0, 1},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			store := newStore(t)
			save(t, store, now, Page{Launches: []Launch{a, b, c}})
			if changes := save(t, store, test.at, test.page); len(changes) != test.changes {
				t.Errorf("changes: %v", changes)
			}
			left, err := loadAll(store.db)
			if err != nil || len(left) != test.left {
				t.Errorf("%d launches left, error %v", len(left), err)
			}
		})
	}
}

func TestNextPoll(t *testing.T) {
	far, near := launch("far", now.Add(5*time.Hour)), launch("near", now.Add(30*time.Minute))
	dateOnly := launch("date", now.Add(30*time.Minute))
	dateOnly.NetPrecision = &Abbrev{"DAY"}
	tests := []struct {
		name   string
		launch Launch
		ago    []time.Duration
		want   time.Duration
	}{
		{"first start", far, nil, 0},
		{"no launch soon", far, []time.Duration{4 * time.Minute}, 6 * time.Minute},
		{"launch soon", near, []time.Duration{4 * time.Minute}, time.Minute},
		{"time not known", dateOnly, []time.Duration{4 * time.Minute}, 6 * time.Minute},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			store := newStore(t)
			save(t, store, now, Page{Launches: []Launch{test.launch}})
			for _, ago := range test.ago {
				store.RecordRequest(now.Add(-ago))
			}
			next, err := (&Poller{store: store}).nextPoll(now)
			if err != nil || next.Sub(now) != test.want {
				t.Errorf("next in %s, error %v", next.Sub(now), err)
			}
		})
	}
}

func TestRetriesSoonerAfterFailure(t *testing.T) {
	store := newStore(t)
	store.RecordRequest(now)
	next, err := (&Poller{store: store, failed: true}).nextPoll(now)
	if err != nil || next.Sub(now) != retryInterval {
		t.Errorf("next in %s, error %v", next.Sub(now), err)
	}
}

func TestBudgetIsNeverExceeded(t *testing.T) {
	store := newStore(t)
	for i := range hourlyBudget {
		store.RecordRequest(now.Add(-50*time.Minute + time.Duration(i)*time.Minute))
	}
	next, err := (&Poller{store: store}).nextPoll(now)
	if err != nil || next.Before(now.Add(10*time.Minute)) {
		t.Errorf("next in %s, error %v", next.Sub(now), err)
	}
}

const upstream = `{"results":[
 {"id":"x","url":"u","name":"Falcon 9 | X","status":{"id":1,"abbrev":"Go"},"last_updated":"2026-12-26T10:00:00Z",
  "net":"2026-12-26T13:00:00Z","window_start":null,"window_end":null,"net_precision":{"abbrev":"MIN"},
  "launch_service_provider":{"name":"SpaceX","secret_extra":1},"rocket":{"configuration":{"name":"Falcon 9"}},"mission":null,
  "pad":{"name":"P","latitude":1.5,"longitude":-2.5,"country":{"alpha_3_code":"USA"},"location":{"name":"L","description":null,"timezone_name":"America/New_York"}},
  "webcast_live":false,"image":{"image_url":"i","credit":"c"},"timeline":[{"type":{"abbrev":"MECO"},"relative_time":"PT2M"}],
  "vid_urls":[{"url":"https://youtu.be/abcdefg","live":true,"priority":10}]},
 {"id":"broken","net":"soon"}]}`

func TestPollAndServe(t *testing.T) {
	requests, status := 0, http.StatusOK
	source := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests++
		if r.URL.Path != "/launches/" || r.URL.Query().Get("mode") != "detailed" || r.Header.Get("Authorization") != "Token key" {
			t.Errorf("unexpected request %s", r.URL)
		}
		w.Header().Set("Retry-After", "77")
		w.WriteHeader(status)
		fmt.Fprint(w, upstream)
	}))
	defer source.Close()

	store := newStore(t)
	clock := now
	api := (&API{store: store, now: func() time.Time { return clock }}).Handler()
	get := func(path, tag string) *httptest.ResponseRecorder {
		request := httptest.NewRequest("GET", path, nil)
		request.Header.Set("If-None-Match", tag)
		recorder := httptest.NewRecorder()
		api.ServeHTTP(recorder, request)
		return recorder
	}

	if code := get("/v1/launches", "").Code; code != http.StatusServiceUnavailable {
		t.Errorf("before the first download: %d", code)
	}

	poller := &Poller{store: store, client: source.Client(), baseURL: source.URL, token: "key"}
	if err := poller.poll(context.Background(), now); err != nil {
		t.Fatal(err)
	}

	list := get("/v1/launches", "")
	var page struct{ Results []map[string]any }
	if err := json.Unmarshal(list.Body.Bytes(), &page); err != nil || len(page.Results) != 1 {
		t.Fatalf("list: %s", list.Body)
	}
	if _, ok := page.Results[0]["vid_urls"]; ok || strings.Contains(list.Body.String(), "secret_extra") {
		t.Errorf("the list has more than it needs: %s", list.Body)
	}
	if code := get("/v1/launches", "W/"+list.Header().Get("ETag")).Code; code != http.StatusNotModified {
		t.Errorf("matching tag: %d", code)
	}
	detail := get("/v1/launches/x", "").Body.String()
	for _, part := range []string{`"youtu.be`, `"MECO"`, `"image_url":"i"`, `"mission":null`} {
		if !strings.Contains(detail, strings.TrimPrefix(part, `"`)) {
			t.Errorf("detail lacks %s: %s", part, detail)
		}
	}
	if code := get("/v1/launches/nope", "").Code; code != http.StatusNotFound {
		t.Errorf("unknown launch: %d", code)
	}
	if code := get("/health", "").Code; code != http.StatusOK {
		t.Errorf("health: %d", code)
	}

	status = http.StatusTooManyRequests
	if err := poller.poll(context.Background(), now); err != (rateLimited{77 * time.Second}) {
		t.Errorf("rate limit: %v", err)
	}
	if recorded, _ := store.Requests(now.Add(-time.Hour)); len(recorded) != requests {
		t.Errorf("%d of %d requests recorded", len(recorded), requests)
	}

	clock = now.Add(90 * time.Minute)
	if a, b := get("/health", "").Code, get("/v1/launches", "").Code; a != 503 || b != 200 {
		t.Errorf("after 90 minutes: health %d, list %d", a, b)
	}
	clock = now.Add(3 * time.Hour)
	if code := get("/v1/launches", "").Code; code != http.StatusServiceUnavailable {
		t.Errorf("after 3 hours: %d", code)
	}
}

func TestDetailAlwaysHasVideos(t *testing.T) {
	body, err := launch("a", now).MarshalDetail()
	if err != nil || strings.Count(string(body), `"vid_urls":[]`) != 1 {
		t.Errorf("%s, error %v", body, err)
	}
}

func TestKeepsPlannedLandings(t *testing.T) {
	const stage = `{"type":"Strap-On Booster","landing":{"attempt":true,"type":{"abbrev":"RTLS"}}}`
	var rocket Rocket
	if err := json.Unmarshal([]byte(`{"configuration":{"name":"Falcon Heavy"},"launcher_stage":[`+stage+`]}`), &rocket); err != nil {
		t.Fatal(err)
	}
	data, err := json.Marshal(Launch{Rocket: &rocket}.summary())
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(data), `"launcher_stage":[`+stage+`]`) {
		t.Errorf("the landing is missing from %s", data)
	}
}

func TestDetailSaysWhereBoostersLand(t *testing.T) {
	const (
		ship = `{"attempt":true,"type":{"abbrev":"ASDS"},"downrange_distance":611.5,` +
			`"landing_location":{"abbrev":"ASOG","latitude":null,"longitude":null}}`
		zone = `{"attempt":true,"type":{"abbrev":"RTLS"},"downrange_distance":0,` +
			`"landing_location":{"abbrev":"LZ-40","latitude":28.563438,"longitude":-80.575262}}`
		old = `{"attempt":true,"type":{"abbrev":"RTLS"}}`
	)
	// A page of Launch Library's with one launch.
	page := func(landing string) Page {
		page, err := decodePage([]byte(`{"results":[{"id":"a","name":"Falcon 9 | a","status":{"abbrev":"Go"},
			"last_updated":"2026-12-26T12:00:00Z","net":"2026-12-26T13:00:00Z","launch_service_provider":{"name":"SpaceX"},
			"rocket":{"configuration":{"name":"Falcon 9"},"launcher_stage":[{"type":"Core","landing":` + landing + `}]},
			"pad":{"name":"SLC-40","latitude":28.56,"longitude":-80.58,"location":{"name":"Florida"}}}]}`))
		if err != nil {
			t.Fatal(err)
		}
		return page
	}
	for name, landing := range map[string]string{"ship": ship, "landing zone": zone} {
		t.Run(name, func(t *testing.T) {
			store := newStore(t)
			// A launch stored before the landing place was kept.
			save(t, store, now, page(old))
			if changes := save(t, store, now, page(landing)); len(changes) != 0 {
				t.Errorf("a landing place is not a change to tell people about: %v", changes)
			}
			response := httptest.NewRecorder()
			api := &API{store: store, now: func() time.Time { return now }}
			api.Handler().ServeHTTP(response, httptest.NewRequest("GET", "/v1/launches/a", nil))
			if response.Code != http.StatusOK || !strings.Contains(response.Body.String(), `"landing":`+landing) {
				t.Errorf("status %d, the landing is missing from %s", response.Code, response.Body)
			}
		})
	}
}
