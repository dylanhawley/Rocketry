package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"strconv"
	"time"

	_ "modernc.org/sqlite"
)

const schema = `
CREATE TABLE IF NOT EXISTS launches (
	id   TEXT PRIMARY KEY,
	net  INTEGER NOT NULL,
	data TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS launches_net ON launches (net);
-- What changed between two downloads, kept to look back on.
CREATE TABLE IF NOT EXISTS changes (
	id        INTEGER PRIMARY KEY AUTOINCREMENT,
	launch_id TEXT NOT NULL,
	name      TEXT NOT NULL,
	field     TEXT NOT NULL,
	old       TEXT NOT NULL,
	new       TEXT NOT NULL,
	seen_at   INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS changes_seen_at ON changes (seen_at);
-- Requests to Launch Library, kept so that a restart cannot exceed its hourly limit.
CREATE TABLE IF NOT EXISTS requests (at INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS state (key TEXT PRIMARY KEY, value TEXT NOT NULL);
-- Phones that want notifications, and which kinds. The push token is all that identifies one.
CREATE TABLE IF NOT EXISTS devices (
	token    TEXT PRIMARY KEY,
	schedule INTEGER NOT NULL,
	webcast  INTEGER NOT NULL,
	result   INTEGER NOT NULL
);
-- The launches a phone follows, each with what the phone was last told about it.
CREATE TABLE IF NOT EXISTS follows (
	token     TEXT NOT NULL,
	launch_id TEXT NOT NULL,
	name      TEXT NOT NULL,
	net       INTEGER NOT NULL,
	has_time  INTEGER NOT NULL,
	status    TEXT NOT NULL,
	live      INTEGER NOT NULL,
	PRIMARY KEY (token, launch_id)
);
-- What people wrote in the app's feedback form, until it is emailed.
CREATE TABLE IF NOT EXISTS feedback (
	id          INTEGER PRIMARY KEY AUTOINCREMENT,
	kind        TEXT NOT NULL,
	message     TEXT NOT NULL,
	email       TEXT NOT NULL,
	app_version TEXT NOT NULL,
	system      TEXT NOT NULL,
	device      TEXT NOT NULL,
	at          INTEGER NOT NULL,
	attempts    INTEGER NOT NULL DEFAULT 0
);
`

const (
	// historyPeriod is how far back the app shows launches.
	historyPeriod = 7 * 24 * time.Hour
	// changesPeriod is how long recorded changes are kept.
	changesPeriod = 90 * 24 * time.Hour
)

// Change is one difference between two downloads of a launch.
type Change struct {
	LaunchID, Name, Field, Old, New string
}

type Store struct {
	db *sql.DB
}

func openStore(path string) (*Store, error) {
	db, err := sql.Open("sqlite", "file:"+path+"?_pragma=journal_mode(WAL)&_pragma=busy_timeout(5000)")
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	if _, err := db.Exec(schema); err != nil {
		db.Close()
		return nil, err
	}
	return &Store{db}, nil
}

func (s *Store) Close() error { return s.db.Close() }

// Save stores a page and returns what changed since the last one.
func (s *Store) Save(page Page, now time.Time) ([]Change, error) {
	tx, err := s.db.Begin()
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()

	known, err := loadAll(tx)
	if err != nil {
		return nil, err
	}

	var changes []Change
	seen := map[string]bool{}
	var lastCovered time.Time
	for _, launch := range page.Launches {
		net, err := launch.NetTime()
		if err != nil {
			return nil, err
		}
		seen[launch.ID] = true
		if net.After(lastCovered) {
			lastCovered = net
		}
		if old, ok := known[launch.ID]; ok {
			changes = append(changes, diff(old, launch)...)
		}
		data, err := json.Marshal(launch)
		if err != nil {
			return nil, err
		}
		if _, err := tx.Exec(`INSERT INTO launches (id, net, data) VALUES (?, ?, ?)
			ON CONFLICT (id) DO UPDATE SET net = excluded.net, data = excluded.data`,
			launch.ID, net.Unix(), string(data)); err != nil {
			return nil, err
		}
	}

	oldest := now.Add(-historyPeriod)
	for id, launch := range known {
		if seen[id] {
			continue
		}
		net, err := launch.NetTime()
		if err != nil {
			return nil, err
		}
		expired := net.Before(oldest)
		// A launch missing from the period that the page covers was withdrawn, unless it could be one that was skipped.
		withdrawn := !expired && page.Skipped == 0 && net.Before(lastCovered)
		if withdrawn {
			changes = append(changes, Change{id, launch.Name, "withdrawn", "", launch.Net})
		}
		if expired || withdrawn {
			if _, err := tx.Exec(`DELETE FROM launches WHERE id = ?`, id); err != nil {
				return nil, err
			}
		}
	}

	for _, c := range changes {
		if _, err := tx.Exec(`INSERT INTO changes (launch_id, name, field, old, new, seen_at) VALUES (?, ?, ?, ?, ?, ?)`,
			c.LaunchID, c.Name, c.Field, c.Old, c.New, now.Unix()); err != nil {
			return nil, err
		}
	}
	if _, err := tx.Exec(`DELETE FROM changes WHERE seen_at < ?`, now.Add(-changesPeriod).Unix()); err != nil {
		return nil, err
	}
	if _, err := tx.Exec(`INSERT INTO state (key, value) VALUES ('last_success', ?)
		ON CONFLICT (key) DO UPDATE SET value = excluded.value`, strconv.FormatInt(now.Unix(), 10)); err != nil {
		return nil, err
	}
	return changes, tx.Commit()
}

// diff lists the changes that someone waiting for a launch would care about.
func diff(old, new Launch) []Change {
	var changes []Change
	add := func(field, a, b string) {
		if a != b {
			changes = append(changes, Change{new.ID, new.Name, field, a, b})
		}
	}
	add("net", old.Net, new.Net)
	add("net_precision", old.NetPrecision.text(), new.NetPrecision.text())
	add("status", old.Status.text(), new.Status.text())
	add("webcast_live", liveText(old), liveText(new))
	return changes
}

func (a *Abbrev) text() string {
	if a == nil {
		return ""
	}
	return a.Abbrev
}

func liveText(l Launch) string {
	return strconv.FormatBool(l.WebcastLive != nil && *l.WebcastLive)
}

type querier interface {
	Query(query string, args ...any) (*sql.Rows, error)
}

func scanLaunches(q querier, query string, args ...any) ([]Launch, error) {
	rows, err := q.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	launches := []Launch{}
	for rows.Next() {
		var data string
		if err := rows.Scan(&data); err != nil {
			return nil, err
		}
		var launch Launch
		if err := json.Unmarshal([]byte(data), &launch); err != nil {
			return nil, fmt.Errorf("stored launch: %w", err)
		}
		launches = append(launches, launch)
	}
	return launches, rows.Err()
}

func loadAll(q querier) (map[string]Launch, error) {
	launches, err := scanLaunches(q, `SELECT data FROM launches`)
	if err != nil {
		return nil, err
	}
	byID := make(map[string]Launch, len(launches))
	for _, launch := range launches {
		byID[launch.ID] = launch
	}
	return byID, nil
}

// Launches returns the last week's launches and the upcoming ones, soonest first.
func (s *Store) Launches(now time.Time) ([]Launch, error) {
	return scanLaunches(s.db, `SELECT data FROM launches WHERE net >= ? ORDER BY net, id`, now.Add(-historyPeriod).Unix())
}

// Launch returns one launch, or nil if it is not known.
func (s *Store) Launch(id string) (*Launch, error) {
	launches, err := scanLaunches(s.db, `SELECT data FROM launches WHERE id = ?`, id)
	if err != nil || len(launches) == 0 {
		return nil, err
	}
	return &launches[0], nil
}

// LastSuccess is when launches were last downloaded, or the zero time.
func (s *Store) LastSuccess() (time.Time, error) {
	var value string
	err := s.db.QueryRow(`SELECT value FROM state WHERE key = 'last_success'`).Scan(&value)
	if errors.Is(err, sql.ErrNoRows) {
		return time.Time{}, nil
	}
	if err != nil {
		return time.Time{}, err
	}
	seconds, err := strconv.ParseInt(value, 10, 64)
	return time.Unix(seconds, 0), err
}

// RecordRequest notes a request before it is sent, so that a failed one counts too.
func (s *Store) RecordRequest(now time.Time) error {
	if _, err := s.db.Exec(`DELETE FROM requests WHERE at < ?`, now.Add(-2*time.Hour).Unix()); err != nil {
		return err
	}
	_, err := s.db.Exec(`INSERT INTO requests (at) VALUES (?)`, now.Unix())
	return err
}

// Requests returns the times of the requests since a time, oldest first.
func (s *Store) Requests(since time.Time) ([]time.Time, error) {
	rows, err := s.db.Query(`SELECT at FROM requests WHERE at > ? ORDER BY at`, since.Unix())
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var times []time.Time
	for rows.Next() {
		var at int64
		if err := rows.Scan(&at); err != nil {
			return nil, err
		}
		times = append(times, time.Unix(at, 0))
	}
	return times, rows.Err()
}
