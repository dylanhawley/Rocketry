// Command server keeps a copy of upcoming launches from Launch Library 2 and serves it to the Rocketry app.
// It also notifies the phones that follow a launch when the launch changes, and emails feedback from the app.
package main

import (
	"context"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"sync"
	"syscall"
	"time"
)

func main() {
	if err := run(); err != nil {
		slog.Error("stopped", "error", err)
		os.Exit(1)
	}
}

func run() error {
	store, err := openStore(setting("ROCKETRY_DB", "rocketry.db"))
	if err != nil {
		return err
	}
	defer store.Close()

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	poller := &Poller{
		store:   store,
		client:  &http.Client{},
		baseURL: setting("LL2_URL", "https://ll.thespacedevs.com/2.3.0"),
		token:   os.Getenv("LL2_TOKEN"),
	}
	if pattern := os.Getenv("APNS_KEY"); pattern != "" {
		// A missing key stops notifications, but not the launches.
		if apns, err := newAPNs(pattern, os.Getenv("APNS_TEAM_ID"), setting("APNS_TOPIC", "com.dhawley.Rocketry"),
			setting("APNS_URL", "https://api.push.apple.com")); err != nil {
			slog.Error("notifications are off", "error", err)
		} else {
			poller.notifier = &Notifier{store: store, sender: apns}
			slog.Info("notifications are on", "key", apns.keyID)
		}
	}
	var mailer *Mailer
	if account := (SMTP{
		Addr:     setting("SMTP_ADDR", "smtp.gmail.com:587"),
		User:     os.Getenv("SMTP_USER"),
		Password: os.Getenv("SMTP_PASSWORD"),
	}); account.User != "" && account.Password != "" {
		mailer = newMailer(store, account, setting("FEEDBACK_TO", account.User))
		slog.Info("feedback is emailed")
	} else {
		slog.Warn("feedback is kept but not emailed, because there is no mail account")
	}
	var working sync.WaitGroup
	working.Go(func() { poller.Run(ctx) })
	if mailer != nil {
		working.Go(func() { mailer.Run(ctx) })
	}

	server := &http.Server{
		Addr:              setting("ROCKETRY_ADDR", ":8080"),
		Handler:           (&API{store: store, now: time.Now, mailer: mailer}).Handler(),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       2 * time.Minute,
	}
	failed := make(chan error, 1)
	go func() { failed <- server.ListenAndServe() }()
	slog.Info("listening", "address", server.Addr)

	select {
	case err = <-failed:
		stop()
	case <-ctx.Done():
		shutdown, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		err = server.Shutdown(shutdown)
	}
	working.Wait()
	if errors.Is(err, http.ErrServerClosed) {
		return nil
	}
	return err
}

func setting(name, fallback string) string {
	if value := os.Getenv(name); value != "" {
		return value
	}
	return fallback
}
