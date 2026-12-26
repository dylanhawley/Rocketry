package main

import (
	"database/sql"
	"encoding/hex"
	"errors"
	"time"
)

const (
	maxDeviceBody = 16 << 10
	// maxFollows is as many launches as the app shows.
	maxFollows = 100
	// maxDevices keeps made-up sign-ups from filling the disk.
	maxDevices = 100_000
)

var errFull = errors.New("no room for more devices")

// Device is a phone's sign-up for notifications.
type Device struct {
	Token    string   `json:"token"`
	Launches []string `json:"launches"`
	Alerts   Alerts   `json:"alerts"`
}

// Alerts are the kinds of news a phone wants about the launches it follows.
type Alerts struct {
	// Schedule covers new times, holds and withdrawn launches.
	Schedule bool `json:"schedule"`
	Webcast  bool `json:"webcast"`
	Result   bool `json:"result"`
}

func (d Device) validate() error {
	// Apple does not promise a length.
	if raw, err := hex.DecodeString(d.Token); err != nil || len(raw) < 16 || len(raw) > 256 {
		return errors.New("not a push token")
	}
	if len(d.Launches) > maxFollows {
		return errors.New("too many launches")
	}
	return nil
}

// News is what a phone can be told about a launch.
type News struct {
	Net     time.Time
	HasTime bool
	Status  string
	Live    bool
}

func newsOf(l Launch) (News, error) {
	net, err := l.NetTime()
	return News{net, l.HasTime(), l.Status.text(), l.WebcastLive != nil && *l.WebcastLive}, err
}

// Follow is one launch that a phone follows.
type Follow struct {
	Token, LaunchID, Name string
	Alerts                Alerts
	// Told is what the phone was last told, or what was known when it began to follow the launch.
	Told News
}

// SaveDevice replaces a phone's sign-up. Launches that are not known are left out.
func (s *Store) SaveDevice(d Device) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()

	followed := map[string]bool{}
	rows, err := tx.Query(`SELECT launch_id FROM follows WHERE token = ?`, d.Token)
	if err != nil {
		return err
	}
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return err
		}
		followed[id] = true
	}
	if err := rows.Close(); err != nil {
		return err
	}

	for _, id := range d.Launches {
		if followed[id] {
			// Keep what the phone was told, so that news it has not had yet is still sent.
			delete(followed, id)
			continue
		}
		launches, err := scanLaunches(tx, `SELECT data FROM launches WHERE id = ?`, id)
		if err != nil {
			return err
		}
		if len(launches) == 0 {
			continue
		}
		news, err := newsOf(launches[0])
		if err != nil {
			return err
		}
		if err := saveFollow(tx, d.Token, id, launches[0].Name, news); err != nil {
			return err
		}
	}
	for id := range followed {
		if _, err := tx.Exec(`DELETE FROM follows WHERE token = ? AND launch_id = ?`, d.Token, id); err != nil {
			return err
		}
	}

	if _, err := tx.Exec(`INSERT INTO devices (token, schedule, webcast, result) VALUES (?, ?, ?, ?)
		ON CONFLICT (token) DO UPDATE SET schedule = excluded.schedule, webcast = excluded.webcast, result = excluded.result`,
		d.Token, d.Alerts.Schedule, d.Alerts.Webcast, d.Alerts.Result); err != nil {
		return err
	}
	if err := forgetIdleDevices(tx); err != nil {
		return err
	}
	var count int
	if err := tx.QueryRow(`SELECT COUNT(*) FROM devices`).Scan(&count); err != nil {
		return err
	}
	if count > maxDevices {
		return errFull
	}
	return tx.Commit()
}

type execer interface {
	Exec(query string, args ...any) (sql.Result, error)
}

func saveFollow(e execer, token, id, name string, told News) error {
	_, err := e.Exec(`INSERT INTO follows (token, launch_id, name, net, has_time, status, live) VALUES (?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT (token, launch_id) DO UPDATE SET name = excluded.name, net = excluded.net,
			has_time = excluded.has_time, status = excluded.status, live = excluded.live`,
		token, id, name, told.Net.Unix(), told.HasTime, told.Status, told.Live)
	return err
}

func forgetIdleDevices(e execer) error {
	_, err := e.Exec(`DELETE FROM devices WHERE token NOT IN (SELECT token FROM follows)`)
	return err
}

// Follows returns every followed launch of every phone.
func (s *Store) Follows() ([]Follow, error) {
	rows, err := s.db.Query(`SELECT f.token, f.launch_id, f.name, d.schedule, d.webcast, d.result,
		f.net, f.has_time, f.status, f.live FROM follows f JOIN devices d ON d.token = f.token ORDER BY f.rowid`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var follows []Follow
	for rows.Next() {
		var f Follow
		var net int64
		if err := rows.Scan(&f.Token, &f.LaunchID, &f.Name, &f.Alerts.Schedule, &f.Alerts.Webcast, &f.Alerts.Result,
			&net, &f.Told.HasTime, &f.Told.Status, &f.Told.Live); err != nil {
			return nil, err
		}
		f.Told.Net = time.Unix(net, 0)
		follows = append(follows, f)
	}
	return follows, rows.Err()
}

// SetTold records what a phone was told, unless it stopped following the launch in the meantime.
func (s *Store) SetTold(f Follow, told News) error {
	_, err := s.db.Exec(`UPDATE follows SET net = ?, has_time = ?, status = ?, live = ? WHERE token = ? AND launch_id = ?`,
		told.Net.Unix(), told.HasTime, told.Status, told.Live, f.Token, f.LaunchID)
	return err
}

// Unfollow forgets a launch that is gone, and the phone too if it follows nothing else.
func (s *Store) Unfollow(f Follow) error {
	if _, err := s.db.Exec(`DELETE FROM follows WHERE token = ? AND launch_id = ?`, f.Token, f.LaunchID); err != nil {
		return err
	}
	return forgetIdleDevices(s.db)
}

// Forget deletes a phone that can't be reached any more.
func (s *Store) Forget(token string) error {
	if _, err := s.db.Exec(`DELETE FROM follows WHERE token = ?`, token); err != nil {
		return err
	}
	return forgetIdleDevices(s.db)
}
