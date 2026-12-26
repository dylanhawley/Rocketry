package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

var token = strings.Repeat("ab", 32)

type fakeSender struct {
	sent []string
	err  error
}

func (s *fakeSender) Send(_ context.Context, token string, push Push, _ time.Time) error {
	if s.err == nil {
		s.sent = append(s.sent, push.Title+": "+push.Body)
	}
	return s.err
}

func falcon(net time.Time) Launch {
	l := launch("a", net)
	l.Name = "Falcon 9 | Starlink (Group 1)"
	l.Rocket.Configuration.Name = "Falcon 9"
	l.Pad.Location.TimezoneName = "America/New_York"
	return l
}

func count(t *testing.T, store *Store, table string) int {
	t.Helper()
	var n int
	if err := store.db.QueryRow("SELECT COUNT(*) FROM " + table).Scan(&n); err != nil {
		t.Fatal(err)
	}
	return n
}

func TestNews(t *testing.T) {
	net := now.Add(5 * time.Hour) // 12:00 PM EST
	all := Alerts{true, true, true}
	tests := []struct {
		name   string
		alerts Alerts
		change func(*Launch)
		want   string
	}{
		{"nothing", all, func(l *Launch) {}, ""},
		{"small move", all, func(l *Launch) { l.Net = net.Add(14 * time.Minute).Format(time.RFC3339) }, ""},
		{"delay", all, func(l *Launch) { l.Net = net.Add(24*time.Hour + 30*time.Minute).Format(time.RFC3339) },
			"Falcon 9 is now set to launch December 27 at 12:30 PM EST."},
		{"delay, not wanted", Alerts{false, true, true}, func(l *Launch) { l.Net = net.Add(time.Hour).Format(time.RFC3339) }, ""},
		{"time lost", all, func(l *Launch) { l.NetPrecision = &Abbrev{"DAY"} }, "Falcon 9 no longer has a set launch time."},
		{"hold", all, func(l *Launch) { l.Status = &Abbrev{"Hold"} }, "The countdown is on hold."},
		{"webcast", all, func(l *Launch) { l.WebcastLive = ptr(true) }, "The webcast is live."},
		{"webcast, not wanted", Alerts{true, false, true}, func(l *Launch) { l.WebcastLive = ptr(true) }, ""},
		{"moved and live", all, func(l *Launch) {
			l.Net, l.WebcastLive = net.Add(time.Hour).Format(time.RFC3339), ptr(true)
		}, "Falcon 9 is now set to launch December 26 at 1:00 PM EST. The webcast is live."},
		{"success with a corrected time", all, func(l *Launch) {
			l.Net, l.Status, l.WebcastLive = now.Add(-time.Hour).Format(time.RFC3339), &Abbrev{"Success"}, ptr(true)
		}, "Falcon 9 launched successfully."},
		{"failure", all, func(l *Launch) { l.Status = &Abbrev{"Failure"} }, "Falcon 9 failed to complete its launch."},
		{"result, not wanted", Alerts{true, true, false}, func(l *Launch) { l.Status = &Abbrev{"Success"} }, ""},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			before := falcon(net)
			told, err := newsOf(before)
			if err != nil {
				t.Fatal(err)
			}
			after := falcon(net)
			test.change(&after)
			_, push, err := news(Follow{Token: token, LaunchID: "a", Name: before.Name, Alerts: test.alerts, Told: told}, &after, now)
			if err != nil {
				t.Fatal(err)
			}
			got := ""
			if push != nil {
				got = push.Body
				if push.Title != "Starlink" {
					t.Errorf("title %q", push.Title)
				}
			}
			if got != test.want {
				t.Errorf("got %q, want %q", got, test.want)
			}
		})
	}
}

func TestTimeBecomesKnown(t *testing.T) {
	before := falcon(now.Add(5 * time.Hour))
	before.NetPrecision = &Abbrev{"DAY"}
	told, _ := newsOf(before)
	after := falcon(now.Add(5 * time.Hour))
	_, push, err := news(Follow{Alerts: Alerts{Schedule: true}, Told: told}, &after, now)
	if err != nil || push == nil || !strings.Contains(push.Body, "12:00 PM EST") {
		t.Errorf("%v, error %v", push, err)
	}
}

func TestExpiry(t *testing.T) {
	for _, test := range []struct{ net, want time.Duration }{
		{-time.Hour, pushLife}, {time.Hour, pushLife}, {5 * 24 * time.Hour, 5 * 24 * time.Hour}, {90 * 24 * time.Hour, maxPushLife},
	} {
		if got := expiry(now.Add(test.net), now).Sub(now); got != test.want {
			t.Errorf("launch in %s: expires in %s, want %s", test.net, got, test.want)
		}
	}
}

func TestNotify(t *testing.T) {
	store, sender := newStore(t), &fakeSender{}
	notifier := &Notifier{store, sender}
	net := now.Add(5 * time.Hour)
	other := launch("z", now.Add(10*time.Hour))
	notify := func(net time.Time, want int) {
		t.Helper()
		save(t, store, now, Page{Launches: []Launch{falcon(net), other}})
		if err := notifier.Notify(context.Background(), now); (err != nil) != (sender.err != nil) {
			t.Fatalf("error %v", err)
		}
		if len(sender.sent) != want {
			t.Fatalf("sent %q, want %d", sender.sent, want)
		}
	}
	save(t, store, now, Page{Launches: []Launch{falcon(net), other}})
	if err := store.SaveDevice(Device{token, []string{"a", "unknown"}, Alerts{Schedule: true}}); err != nil {
		t.Fatal(err)
	}
	if n := count(t, store, "follows"); n != 1 {
		t.Fatalf("%d follows", n)
	}

	notify(net, 0)
	notify(net.Add(10*time.Minute), 0)
	notify(net.Add(20*time.Minute), 1) // Small moves add up.
	notify(net.Add(20*time.Minute), 1)

	sender.err = errors.New("offline")
	notify(net.Add(time.Hour), 1)
	// Signing up again must not lose the news.
	if err := store.SaveDevice(Device{token, []string{"a"}, Alerts{Schedule: true}}); err != nil {
		t.Fatal(err)
	}
	sender.err = nil
	notify(net.Add(time.Hour), 2)

	// Withdrawn: told once, then nothing about the phone is left.
	save(t, store, now, Page{Launches: []Launch{other}})
	if err := notifier.Notify(context.Background(), now); err != nil {
		t.Fatal(err)
	}
	if len(sender.sent) != 3 || sender.sent[2] != "Starlink: Falcon 9 was removed from the launch schedule." {
		t.Errorf("sent %q", sender.sent)
	}
	if a, b := count(t, store, "follows"), count(t, store, "devices"); a != 0 || b != 0 {
		t.Errorf("%d follows and %d devices left", a, b)
	}
}

func TestForgetsPhonesThatAreGone(t *testing.T) {
	store := newStore(t)
	save(t, store, now, Page{Launches: []Launch{falcon(now.Add(time.Hour)), launch("z", now.Add(2*time.Hour))}})
	store.SaveDevice(Device{token, []string{"a", "z"}, Alerts{Schedule: true}})
	save(t, store, now, Page{Launches: []Launch{falcon(now.Add(3 * time.Hour)), launch("z", now.Add(4*time.Hour))}})
	if err := (&Notifier{store, &fakeSender{err: errGone}}).Notify(context.Background(), now); err != nil {
		t.Fatal(err)
	}
	if a, b := count(t, store, "follows"), count(t, store, "devices"); a != 0 || b != 0 {
		t.Errorf("%d follows and %d devices left", a, b)
	}
}

func TestDeviceEndpoint(t *testing.T) {
	store := newStore(t)
	save(t, store, now, Page{Launches: []Launch{falcon(now.Add(time.Hour))}})
	api := (&API{store: store, now: func() time.Time { return now }}).Handler()
	body := func(token, launches string) string {
		return fmt.Sprintf(`{"token":"%s","launches":[%s],"alerts":{"schedule":true}}`, token, launches)
	}
	many := strings.Repeat(`"a",`, maxFollows) + `"a"`
	for _, test := range []struct {
		name, body    string
		code, devices int
	}{
		{"not JSON", "x", 400, 0},
		{"not a token", body("../x", `"a"`), 400, 0},
		{"too many launches", body(token, many), 400, 0},
		{"too large", body(token, `"`+strings.Repeat("a", maxDeviceBody)+`"`), 400, 0},
		{"unknown launch", body(token, `"b"`), 204, 0},
		{"follow", body(token, `"a"`), 204, 1},
		{"follow nothing", body(token, ""), 204, 0},
	} {
		recorder := httptest.NewRecorder()
		api.ServeHTTP(recorder, httptest.NewRequest("PUT", "/v1/devices", strings.NewReader(test.body)))
		if n := count(t, store, "devices"); recorder.Code != test.code || n != test.devices {
			t.Errorf("%s: %d, %d devices", test.name, recorder.Code, n)
		}
	}
}

func TestAPNs(t *testing.T) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	der, err := x509.MarshalPKCS8PrivateKey(key)
	if err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	os.WriteFile(filepath.Join(dir, "AuthKey_KEY1234567.p8"), pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der}), 0o600)

	status, reason := 200, ""
	server := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.ProtoMajor != 2 || r.URL.Path != "/3/device/"+token || r.Header.Get("apns-topic") != "topic" ||
			r.Header.Get("apns-push-type") != "alert" || r.Header.Get("apns-expiration") != fmt.Sprint(now.Add(time.Hour).Unix()) || r.Header.Get("apns-collapse-id") != "a" {
			t.Errorf("unexpected request %s %s %v", r.Proto, r.URL, r.Header)
		}
		parts := strings.Split(strings.TrimPrefix(r.Header.Get("Authorization"), "bearer "), ".")
		header, _ := base64.RawURLEncoding.DecodeString(parts[0])
		signature, _ := base64.RawURLEncoding.DecodeString(parts[2])
		digest := sha256.Sum256([]byte(parts[0] + "." + parts[1]))
		if !strings.Contains(string(header), "KEY1234567") || len(signature) != 64 ||
			!ecdsa.Verify(&key.PublicKey, digest[:], new(big.Int).SetBytes(signature[:32]), new(big.Int).SetBytes(signature[32:])) {
			t.Error("bad signature")
		}
		var payload struct {
			Aps struct{ Alert struct{ Title, Body string } }
		}
		data, _ := io.ReadAll(r.Body)
		if json.Unmarshal(data, &payload); payload.Aps.Alert.Title != "T" || payload.Aps.Alert.Body != "B" {
			t.Errorf("payload %s", data)
		}
		w.WriteHeader(status)
		fmt.Fprintf(w, `{"reason":%q}`, reason)
	}))
	server.EnableHTTP2 = true
	server.StartTLS()
	defer server.Close()

	apns, err := newAPNs(filepath.Join(dir, "AuthKey_*.p8"), "TEAM", "topic", server.URL)
	if err != nil {
		t.Fatal(err)
	}
	apns.client = server.Client()
	send := func() error {
		return apns.Send(context.Background(), token, Push{"a", "T", "B", now.Add(time.Hour)}, now)
	}
	if err := send(); err != nil {
		t.Fatal(err)
	}
	for _, test := range []struct {
		status         int
		reason         string
		gone, rejected bool
	}{
		{410, "Unregistered", true, false},
		{400, "BadDeviceToken", true, false},
		{400, "PayloadEmpty", false, true},
		{403, "InvalidProviderToken", false, false},
		{503, "Shutdown", false, false},
	} {
		status, reason = test.status, test.reason
		if err := send(); err == nil || errors.Is(err, errGone) != test.gone || errors.Is(err, errRejected) != test.rejected {
			t.Errorf("%d %s: %v", test.status, test.reason, err)
		}
	}
	if _, err := newAPNs(filepath.Join(dir, "none*"), "TEAM", "topic", ""); err == nil {
		t.Error("a missing key was accepted")
	}
}
