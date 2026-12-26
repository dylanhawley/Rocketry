package main

import (
	"context"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"strconv"
	"time"
)

const (
	pollInterval = 10 * time.Minute
	// closeInterval applies within an hour of a launch. It makes 12 requests an hour.
	closeInterval = 5 * time.Minute
	closePeriod   = time.Hour
	// retryInterval applies after a failure, such as a network that is not up yet when the server starts.
	retryInterval = 2 * time.Minute
	// hourlyBudget stays below the 15 requests an hour that Launch Library allows without a key.
	hourlyBudget = 14

	maxResponse = 32 << 20
)

// rateLimited is returned when Launch Library asks for a pause.
type rateLimited struct{ wait time.Duration }

func (e rateLimited) Error() string { return fmt.Sprintf("rate limited for %s", e.wait) }

// Poller keeps the store up to date with Launch Library.
type Poller struct {
	store   *Store
	client  *http.Client
	baseURL string
	token   string
	// notifier tells phones about changes. It is nil without a push key.
	notifier *Notifier
	// failed is whether the last download failed.
	failed bool
}

// Run polls until the context ends.
func (p *Poller) Run(ctx context.Context) {
	var notBefore time.Time
	for {
		next, err := p.nextPoll(time.Now())
		if err != nil {
			slog.Error("could not plan the next download", "error", err)
			next = time.Now().Add(pollInterval)
		}
		if next.Before(notBefore) {
			next = notBefore
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(time.Until(next)):
		}

		err = p.poll(ctx, time.Now())
		if ctx.Err() != nil {
			return
		}
		p.failed = err != nil
		if limited, ok := err.(rateLimited); ok {
			notBefore = time.Now().Add(limited.wait)
		}
		if err != nil {
			slog.Error("download failed", "error", err)
		} else if p.notifier != nil {
			if err := p.notifier.Notify(ctx, time.Now()); err != nil {
				slog.Error("notifying stopped early", "error", err)
			}
		}
	}
}

// nextPoll is when to download next, from the earlier requests and how close a launch is.
func (p *Poller) nextPoll(now time.Time) (time.Time, error) {
	requests, err := p.store.Requests(now.Add(-time.Hour))
	if err != nil {
		return time.Time{}, err
	}
	if len(requests) == 0 {
		return now, nil
	}
	launches, err := p.store.Launches(now)
	if err != nil {
		return time.Time{}, err
	}
	wait := interval(launches, now)
	if p.failed {
		wait = retryInterval
	}
	next := requests[len(requests)-1].Add(wait)
	if len(requests) >= hourlyBudget {
		free := requests[len(requests)-hourlyBudget].Add(time.Hour + time.Second)
		if free.After(next) {
			next = free
		}
	}
	return next, nil
}

func interval(launches []Launch, now time.Time) time.Duration {
	for _, launch := range launches {
		net, err := launch.NetTime()
		if err == nil && launch.HasTime() && net.Sub(now).Abs() <= closePeriod {
			return closeInterval
		}
	}
	return pollInterval
}

func (p *Poller) poll(ctx context.Context, now time.Time) error {
	if err := p.store.RecordRequest(now); err != nil {
		return err
	}
	data, err := p.download(ctx, now)
	if err != nil {
		return err
	}
	page, err := decodePage(data)
	if err != nil {
		return err
	}
	changes, err := p.store.Save(page, now)
	if err != nil {
		return err
	}
	slog.Info("downloaded", "launches", len(page.Launches), "skipped", page.Skipped, "bytes", len(data), "changes", len(changes))
	for _, c := range changes {
		slog.Info("changed", "launch", c.Name, "field", c.Field, "old", c.Old, "new", c.New)
	}
	return nil
}

func (p *Poller) download(ctx context.Context, now time.Time) ([]byte, error) {
	// The detailed mode includes webcasts, timelines and photos, so one request covers every launch.
	query := url.Values{
		"mode":     {"detailed"},
		"net__gte": {now.Add(-historyPeriod).UTC().Format(time.RFC3339)},
		"ordering": {"net"},
		"limit":    {"100"},
	}
	ctx, cancel := context.WithTimeout(ctx, 90*time.Second)
	defer cancel()
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, p.baseURL+"/launches/?"+query.Encode(), nil)
	if err != nil {
		return nil, err
	}
	request.Header.Set("User-Agent", "launch-cache/1")
	if p.token != "" {
		request.Header.Set("Authorization", "Token "+p.token)
	}
	response, err := p.client.Do(request)
	if err != nil {
		return nil, err
	}
	defer response.Body.Close()
	switch response.StatusCode {
	case http.StatusOK:
		data, err := io.ReadAll(io.LimitReader(response.Body, maxResponse+1))
		if err == nil && len(data) > maxResponse {
			err = fmt.Errorf("response is larger than %d bytes", maxResponse)
		}
		return data, err
	case http.StatusTooManyRequests:
		wait := pollInterval
		if seconds, err := strconv.Atoi(response.Header.Get("Retry-After")); err == nil && seconds > 0 {
			wait = min(time.Duration(seconds)*time.Second, 2*time.Hour)
		}
		return nil, rateLimited{wait}
	default:
		return nil, fmt.Errorf("launch library answered %s", response.Status)
	}
}
