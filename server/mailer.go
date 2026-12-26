package main

import (
	"bytes"
	"context"
	"crypto/tls"
	"fmt"
	"log/slog"
	"mime"
	"mime/quotedprintable"
	"net"
	"net/mail"
	"net/smtp"
	"time"
)

const (
	// mailRetryInterval is how often feedback that could not be emailed is tried again.
	mailRetryInterval = 5 * time.Minute
	mailTimeout       = 30 * time.Second
)

// Mailer emails the feedback that is waiting, and then deletes it from the server.
type Mailer struct {
	store *Store
	send  func(ctx context.Context, message []byte) error
	from  string
	to    string
	// wake is signaled when there is new feedback.
	wake chan struct{}
}

func newMailer(store *Store, smtp SMTP, to string) *Mailer {
	return &Mailer{
		store: store, from: smtp.User, to: to, wake: make(chan struct{}, 1),
		send: func(ctx context.Context, message []byte) error { return smtp.send(ctx, to, message) },
	}
}

// Wake makes the mailer look for new feedback. It does nothing without a mailer.
func (m *Mailer) Wake() {
	if m == nil {
		return
	}
	select {
	case m.wake <- struct{}{}:
	default:
	}
}

// Run emails feedback until the context ends.
func (m *Mailer) Run(ctx context.Context) {
	ticker := time.NewTicker(mailRetryInterval)
	defer ticker.Stop()
	for {
		if err := m.sendWaiting(ctx); err != nil && ctx.Err() == nil {
			slog.Error("emailing feedback failed", "error", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-m.wake:
		case <-ticker.C:
		}
	}
}

func (m *Mailer) sendWaiting(ctx context.Context) error {
	waiting, err := m.store.WaitingFeedback()
	if err != nil {
		return err
	}
	for _, f := range waiting {
		message, err := m.compose(f)
		if err != nil {
			return err
		}
		if err := m.send(ctx, message); err != nil {
			if ctx.Err() == nil {
				if err := m.store.FeedbackFailed(f.ID); err != nil {
					return err
				}
			}
			return err
		}
		if err := m.store.DeleteFeedback(f.ID); err != nil {
			return err
		}
	}
	return nil
}

// compose writes the email. Replies to it go to the person who sent the feedback.
func (m *Mailer) compose(f WaitingFeedback) ([]byte, error) {
	var b bytes.Buffer
	header := func(name, value string) { fmt.Fprintf(&b, "%s: %s\r\n", name, value) }
	header("From", (&mail.Address{Name: "Rocketry Feedback", Address: m.from}).String())
	header("To", (&mail.Address{Address: m.to}).String())
	if f.Email != "" {
		header("Reply-To", (&mail.Address{Address: f.Email}).String())
	}
	header("Subject", mime.QEncoding.Encode("utf-8", f.subject()))
	header("Date", f.At.UTC().Format(time.RFC1123Z))
	header("Message-ID", fmt.Sprintf("<feedback-%d-%d@rocketry.app>", f.ID, f.At.Unix()))
	header("MIME-Version", "1.0")
	header("Content-Type", "text/plain; charset=utf-8")
	header("Content-Transfer-Encoding", "quoted-printable")
	b.WriteString("\r\n")
	body := quotedprintable.NewWriter(&b)
	if _, err := body.Write([]byte(f.text())); err != nil {
		return nil, err
	}
	if err := body.Close(); err != nil {
		return nil, err
	}
	return b.Bytes(), nil
}

// SMTP is the mail account that feedback is sent from.
type SMTP struct {
	// Addr has the port on which the server expects STARTTLS, usually 587.
	Addr, User, Password string
}

func (s SMTP) send(ctx context.Context, to string, message []byte) error {
	host, _, err := net.SplitHostPort(s.Addr)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(ctx, mailTimeout)
	defer cancel()
	conn, err := (&net.Dialer{}).DialContext(ctx, "tcp", s.Addr)
	if err != nil {
		return err
	}
	// Closing the connection ends the conversation when time is up or the server stops.
	defer context.AfterFunc(ctx, func() { conn.Close() })()
	client, err := smtp.NewClient(conn, host)
	if err != nil {
		conn.Close()
		return err
	}
	defer client.Close()
	if err := client.StartTLS(&tls.Config{ServerName: host}); err != nil {
		return err
	}
	if err := client.Auth(smtp.PlainAuth("", s.User, s.Password, host)); err != nil {
		return err
	}
	if err := client.Mail(s.User); err != nil {
		return err
	}
	if err := client.Rcpt(to); err != nil {
		return err
	}
	w, err := client.Data()
	if err != nil {
		return err
	}
	if _, err := w.Write(message); err != nil {
		return err
	}
	// The server accepts the email here. A failed goodbye must not send it twice.
	if err := w.Close(); err != nil {
		return err
	}
	client.Quit()
	return nil
}
