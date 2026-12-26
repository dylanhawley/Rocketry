package main

import (
	"context"
	"errors"
	"log/slog"
	"regexp"
	"strings"
	"time"
	_ "time/tzdata" // The container may have no time zone files.
)

const (
	// minMove is the smallest move of a launch that is worth a notification.
	minMove = 15 * time.Minute
	// pushLife is how long Apple keeps trying to reach a phone that is offline.
	pushLife = 12 * time.Hour
	// maxPushLife is the longest that Apple stores a notification.
	maxPushLife = 30 * 24 * time.Hour
)

// Push is one notification.
type Push struct {
	LaunchID, Title, Body string
	// Expires is when Apple stops trying to deliver it.
	Expires time.Time
}

// expiry keeps news about a launch until it launches, because the phone's own reminder depends on it.
func expiry(net, now time.Time) time.Time {
	expires := now.Add(pushLife)
	if net.After(expires) {
		expires = net
	}
	if last := now.Add(maxPushLife); expires.After(last) {
		expires = last
	}
	return expires
}

var (
	// errGone means that the phone no longer accepts notifications.
	errGone = errors.New("the device is gone")
	// errRejected means that sending the same notification again would not help.
	errRejected = errors.New("the notification was rejected")
)

// Sender delivers a notification. Errors other than errGone and errRejected are worth a retry.
type Sender interface {
	Send(ctx context.Context, token string, push Push, now time.Time) error
}

// Notifier tells phones what changed about the launches they follow.
//
// It compares each launch with what the phone was last told, instead of reacting to single changes.
// So several edits between two downloads make one notification, small moves add up,
// and one that could not be sent is sent after the next download.
type Notifier struct {
	store  *Store
	sender Sender
}

// Notify sends what is new. It stops at the first failure that is not about a single phone.
func (n *Notifier) Notify(ctx context.Context, now time.Time) error {
	follows, err := n.store.Follows()
	if err != nil {
		return err
	}
	launches, err := loadAll(n.store.db)
	if err != nil {
		return err
	}
	gone := map[string]bool{}
	for _, follow := range follows {
		if gone[follow.Token] {
			continue
		}
		var launch *Launch
		if known, ok := launches[follow.LaunchID]; ok {
			launch = &known
		}
		told, push, err := news(follow, launch, now)
		if err != nil {
			return err
		}
		if push != nil {
			err := n.sender.Send(ctx, follow.Token, *push, now)
			switch {
			case errors.Is(err, errGone):
				gone[follow.Token] = true
				if err := n.store.Forget(follow.Token); err != nil {
					return err
				}
				continue
			case errors.Is(err, errRejected):
				slog.Error("notification rejected", "launch", follow.Name, "error", err)
			case err != nil:
				return err
			default:
				slog.Info("notified", "launch", follow.Name, "body", push.Body)
			}
		}
		if launch == nil {
			err = n.store.Unfollow(follow)
		} else if told != follow.Told {
			err = n.store.SetTold(follow, told)
		}
		if err != nil {
			return err
		}
	}
	return nil
}

// news compares a launch with what a phone was told. It returns what the phone will then have been told,
// and the notification to send, if any. A nil launch was withdrawn or is too old to keep.
func news(f Follow, launch *Launch, now time.Time) (News, *Push, error) {
	if launch == nil {
		if !f.Alerts.Schedule || !f.Told.Net.After(now) {
			return f.Told, nil, nil
		}
		vehicle, mission, found := strings.Cut(f.Name, " | ")
		if !found {
			mission, vehicle = f.Name, "This launch"
		}
		return f.Told, &Push{f.LaunchID, title(mission), vehicle + " was removed from the launch schedule.", expiry(f.Told.Net, now)}, nil
	}

	current, err := newsOf(*launch)
	if err != nil {
		return f.Told, nil, err
	}
	vehicle := launch.Rocket.Configuration.Name
	told := current
	var parts []string

	result := resultText(current.Status)
	moved := current.Net.Sub(f.Told.Net).Abs() >= minMove
	switch {
	case result != "":
		if f.Alerts.Result && resultText(f.Told.Status) == "" {
			parts = append(parts, vehicle+" "+result)
		}
	case current.HasTime && (moved || !f.Told.HasTime):
		// A time in the past is a correction of when it lifted off.
		if f.Alerts.Schedule && current.Net.After(now) {
			parts = append(parts, vehicle+" is now set to launch "+timeText(current.Net, launch.Pad.Location.TimezoneName)+".")
		}
	case f.Told.HasTime && !current.HasTime:
		if f.Alerts.Schedule {
			parts = append(parts, vehicle+" no longer has a set launch time.")
		}
	default:
		// Keep the time the phone knows, so that small moves add up.
		told.Net = f.Told.Net
	}
	if current.Status == "Hold" && f.Told.Status != "Hold" && f.Alerts.Schedule {
		parts = append(parts, "The countdown is on hold.")
	}
	if current.Live && !f.Told.Live && result == "" && f.Alerts.Webcast {
		parts = append(parts, "The webcast is live.")
	}
	if len(parts) == 0 {
		return told, nil, nil
	}
	return told, &Push{launch.ID, title(launch.missionName()), strings.Join(parts, " "), expiry(current.Net, now)}, nil
}

func resultText(status string) string {
	switch status {
	case "Success":
		return "launched successfully."
	case "Partial Failure":
		return "launched, but the mission partly failed."
	case "Failure":
		return "failed to complete its launch."
	}
	return ""
}

// timeText writes a time as the app does by default, in the launch site's time zone.
func timeText(t time.Time, zone string) string {
	location, err := time.LoadLocation(zone)
	if err != nil {
		location = time.UTC
	}
	return t.In(location).Format("January 2 at 3:04 PM MST")
}

// missionName is the mission's name, or the part after the bar in "Falcon 9 | Mission".
func (l Launch) missionName() string {
	if l.Mission != nil {
		return l.Mission.Name
	}
	parts := strings.Split(l.Name, " | ")
	return parts[len(parts)-1]
}

var parenthesized = regexp.MustCompile(`\s*\([^)]*\)`)

func title(mission string) string {
	return strings.TrimSpace(parenthesized.ReplaceAllString(mission, ""))
}
