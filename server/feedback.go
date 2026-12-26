package main

import (
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/mail"
	"net/netip"
	"strings"
	"sync"
	"time"
	"unicode"
	"unicode/utf8"
)

const (
	maxFeedbackBody    = 32 << 10
	maxFeedbackMessage = 4000
	// maxFeedbackWaiting keeps made-up feedback from filling the disk while no email can be sent.
	maxFeedbackWaiting = 1000

	feedbackPeriod = 24 * time.Hour
	// feedbackPerSender and feedbackPerPeriod keep one person, or many, from flooding the inbox.
	feedbackPerSender = 10
	feedbackPerPeriod = 200
)

var errFeedbackFull = errors.New("no room for more feedback")

// feedbackKinds are the kinds of feedback, with how each starts the subject of its email.
var feedbackKinds = map[string]string{
	"bug":     "Bug report",
	"feature": "Feature request",
	"other":   "Feedback",
}

// Feedback is what someone wrote in the app's feedback form.
type Feedback struct {
	Kind    string `json:"kind"`
	Message string `json:"message"`
	// Email is where to reply, or empty.
	Email string `json:"email"`
	// Device lines are empty if the sender left them out.
	AppVersion string `json:"app_version"`
	System     string `json:"system"`
	Device     string `json:"device"`
}

func (f *Feedback) validate() error {
	if feedbackKinds[f.Kind] == "" {
		return errors.New("unknown kind of feedback")
	}
	f.Message = strings.TrimSpace(f.Message)
	if f.Message == "" {
		return errors.New("the message is empty")
	}
	if utf8.RuneCountInString(f.Message) > maxFeedbackMessage {
		return errors.New("the message is too long")
	}
	f.Email = strings.TrimSpace(f.Email)
	if f.Email != "" {
		address, err := mail.ParseAddress(f.Email)
		if err != nil || address.Address != f.Email || len(f.Email) > 254 {
			return errors.New("not an email address")
		}
	}
	for _, text := range []string{f.Email, f.AppVersion, f.System, f.Device} {
		if len(text) > 254 || strings.ContainsFunc(text, unicode.IsControl) {
			return errors.New("unreadable device details")
		}
	}
	return nil
}

// WaitingFeedback is feedback that has not been emailed yet.
type WaitingFeedback struct {
	ID int64
	At time.Time
	Feedback
}

// AddFeedback keeps feedback until it is emailed.
func (s *Store) AddFeedback(f Feedback, now time.Time) error {
	result, err := s.db.Exec(`INSERT INTO feedback (kind, message, email, app_version, system, device, at)
		SELECT ?, ?, ?, ?, ?, ?, ? WHERE (SELECT COUNT(*) FROM feedback) < ?`,
		f.Kind, f.Message, f.Email, f.AppVersion, f.System, f.Device, now.Unix(), maxFeedbackWaiting)
	if err != nil {
		return err
	}
	if added, err := result.RowsAffected(); err != nil || added == 0 {
		return errors.Join(err, errFeedbackFull)
	}
	return nil
}

// WaitingFeedback returns the feedback to email. What failed before comes last, so that it can't hold up the rest.
func (s *Store) WaitingFeedback() ([]WaitingFeedback, error) {
	rows, err := s.db.Query(`SELECT id, kind, message, email, app_version, system, device, at FROM feedback ORDER BY attempts, id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var waiting []WaitingFeedback
	for rows.Next() {
		var f WaitingFeedback
		var at int64
		if err := rows.Scan(&f.ID, &f.Kind, &f.Message, &f.Email, &f.AppVersion, &f.System, &f.Device, &at); err != nil {
			return nil, err
		}
		f.At = time.Unix(at, 0)
		waiting = append(waiting, f)
	}
	return waiting, rows.Err()
}

// DeleteFeedback forgets feedback that was emailed.
func (s *Store) DeleteFeedback(id int64) error {
	_, err := s.db.Exec(`DELETE FROM feedback WHERE id = ?`, id)
	return err
}

// FeedbackFailed counts an email that could not be sent.
func (s *Store) FeedbackFailed(id int64) error {
	_, err := s.db.Exec(`UPDATE feedback SET attempts = attempts + 1 WHERE id = ?`, id)
	return err
}

// feedbackLimit counts recent feedback by sender. Addresses are only held in memory, for a day at most.
type feedbackLimit struct {
	mu       sync.Mutex
	since    time.Time
	total    int
	bySender map[string]int
}

// allow counts one more from a sender, and reports whether it is within the limits.
func (l *feedbackLimit) allow(sender string, now time.Time) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.bySender == nil || now.Sub(l.since) >= feedbackPeriod {
		l.since, l.total, l.bySender = now, 0, map[string]int{}
	}
	if l.total >= feedbackPerPeriod || l.bySender[sender] >= feedbackPerSender {
		return false
	}
	l.total++
	l.bySender[sender]++
	return true
}

// senderOf is the network address that a request came from. Cloudflare passes it on in a header.
func senderOf(r *http.Request) string {
	text := r.Header.Get("CF-Connecting-IP")
	if text == "" {
		text, _, _ = net.SplitHostPort(r.RemoteAddr)
	}
	address, err := netip.ParseAddr(text)
	if err != nil {
		return ""
	}
	if address = address.Unmap(); address.Is6() {
		// One connection has a whole range of IPv6 addresses.
		if network, err := address.Prefix(64); err == nil {
			return network.String()
		}
	}
	return address.String()
}

// subject is the first line of the message, shortened, after the kind of feedback.
func (f Feedback) subject() string {
	line, _, _ := strings.Cut(f.Message, "\n")
	line = strings.TrimSpace(strings.Map(func(r rune) rune {
		if unicode.IsControl(r) {
			return ' '
		}
		return r
	}, line))
	if runes := []rune(line); len(runes) > 60 {
		line = strings.TrimSpace(string(runes[:60])) + "…"
	}
	return fmt.Sprintf("[Rocketry] %s: %s", feedbackKinds[f.Kind], line)
}

// text is the body of the email.
func (f WaitingFeedback) text() string {
	lines := []string{f.Message, "", "--"}
	for _, detail := range []struct{ name, value string }{
		{"Rocketry", f.AppVersion}, {"System", f.System}, {"Device", f.Device},
	} {
		if detail.value != "" {
			lines = append(lines, detail.name+": "+detail.value)
		}
	}
	lines = append(lines, "Sent: "+f.At.UTC().Format("January 2, 2006 15:04 UTC"))
	if f.Email == "" {
		lines = append(lines, "No email address was given, so this can't be answered.")
	} else {
		lines = append(lines, "Reply to this email to answer "+f.Email+".")
	}
	return strings.Join(lines, "\n") + "\n"
}
