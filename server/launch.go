package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"time"
)

// Launch holds the parts of a Launch Library 2 (2.3.0) launch that the app reads.
//
// The field names are Launch Library's own, so the app decodes both sources with the same code.
// Dates stay strings, so that they are passed on exactly as they came.
type Launch struct {
	ID                    string   `json:"id"`
	URL                   string   `json:"url"`
	Name                  string   `json:"name"`
	Status                *Abbrev  `json:"status"`
	LastUpdated           string   `json:"last_updated"`
	Net                   string   `json:"net"`
	WindowStart           *string  `json:"window_start"`
	WindowEnd             *string  `json:"window_end"`
	NetPrecision          *Abbrev  `json:"net_precision"`
	LaunchServiceProvider *Named   `json:"launch_service_provider"`
	Rocket                *Rocket  `json:"rocket"`
	Mission               *Mission `json:"mission"`
	Pad                   *Pad     `json:"pad"`
	WebcastLive           *bool    `json:"webcast_live"`
	Image                 *Image   `json:"image,omitempty"`
	Timeline              []Event  `json:"timeline,omitempty"`
	VidURLs               []VidURL `json:"vid_urls,omitempty"`
}

type Named struct {
	Name string `json:"name"`
}

type Abbrev struct {
	Abbrev string `json:"abbrev"`
}

type Rocket struct {
	Configuration Named   `json:"configuration"`
	LauncherStage []Stage `json:"launcher_stage"`
}

// Stage is a first stage or a side booster. Launch Library lists them once they are assigned.
type Stage struct {
	Type    string   `json:"type"`
	Landing *Landing `json:"landing"`
}

type Landing struct {
	Attempt *bool `json:"attempt"`
	// Type is "RTLS" for a return to the launch site.
	Type *Abbrev `json:"type"`
	// DownrangeDistance is in kilometers from the pad.
	DownrangeDistance *float64         `json:"downrange_distance,omitempty"`
	LandingLocation   *LandingLocation `json:"landing_location,omitempty"`
}

// LandingLocation is a ship or a landing zone. Ships have no coordinates.
type LandingLocation struct {
	Abbrev    *string  `json:"abbrev"`
	Latitude  *float64 `json:"latitude"`
	Longitude *float64 `json:"longitude"`
}

type Mission struct {
	Name        string  `json:"name"`
	Description *string `json:"description"`
	Orbit       *Abbrev `json:"orbit"`
}

type Pad struct {
	Name      string   `json:"name"`
	Latitude  float64  `json:"latitude"`
	Longitude float64  `json:"longitude"`
	Country   *Country `json:"country"`
	Location  Location `json:"location"`
}

type Country struct {
	Alpha3Code string `json:"alpha_3_code"`
}

type Location struct {
	Name         string  `json:"name"`
	Description  *string `json:"description"`
	TimezoneName string  `json:"timezone_name"`
}

type Image struct {
	ImageURL *string `json:"image_url"`
	Credit   *string `json:"credit"`
}

type Event struct {
	Type         Abbrev `json:"type"`
	RelativeTime string `json:"relative_time"`
}

type VidURL struct {
	Priority     *int    `json:"priority"`
	Title        *string `json:"title"`
	Publisher    *string `json:"publisher"`
	FeatureImage *string `json:"feature_image"`
	URL          string  `json:"url"`
	StartTime    *string `json:"start_time"`
	Live         *bool   `json:"live"`
}

// NetTime is the launch time, or an error if it is missing or malformed.
func (l Launch) NetTime() (time.Time, error) {
	return time.Parse(time.RFC3339, l.Net)
}

// HasTime reports whether the time of day is known, and not only the date.
func (l Launch) HasTime() bool {
	if l.NetPrecision == nil {
		return false
	}
	switch l.NetPrecision.Abbrev {
	case "SEC", "MIN", "HR":
		return true
	}
	return false
}

// validate rejects a launch that the app could not decode.
func (l Launch) validate() error {
	switch {
	case l.ID == "":
		return errors.New("no id")
	case l.Status == nil, l.LaunchServiceProvider == nil, l.Rocket == nil, l.Pad == nil:
		return errors.New("a required part is missing")
	}
	for _, date := range []string{l.Net, l.LastUpdated} {
		if _, err := time.Parse(time.RFC3339, date); err != nil {
			return err
		}
	}
	return nil
}

// summary leaves out what only a single launch's page shows.
func (l Launch) summary() Launch {
	l.Image, l.Timeline, l.VidURLs = nil, nil, nil
	return l
}

// MarshalDetail encodes a launch with all its details. The app requires vid_urls, even if empty.
func (l Launch) MarshalDetail() ([]byte, error) {
	type plain Launch
	detail := struct {
		plain
		Timeline []Event  `json:"timeline"`
		VidURLs  []VidURL `json:"vid_urls"`
	}{plain(l), l.Timeline, l.VidURLs}
	if detail.Timeline == nil {
		detail.Timeline = []Event{}
	}
	if detail.VidURLs == nil {
		detail.VidURLs = []VidURL{}
	}
	return json.Marshal(detail)
}

// Page is one downloaded page of launches.
type Page struct {
	Launches []Launch
	// Skipped counts the launches that could not be read.
	Skipped int
}

// decodePage reads a page. One malformed launch does not discard the others.
func decodePage(data []byte) (Page, error) {
	var raw struct {
		Results []json.RawMessage `json:"results"`
	}
	if err := json.Unmarshal(data, &raw); err != nil {
		return Page{}, err
	}
	var page Page
	var firstErr error
	for _, item := range raw.Results {
		var launch Launch
		err := json.Unmarshal(item, &launch)
		if err == nil {
			err = launch.validate()
		}
		if err != nil {
			page.Skipped++
			if firstErr == nil {
				firstErr = err
			}
			continue
		}
		page.Launches = append(page.Launches, launch)
	}
	if len(page.Launches) == 0 {
		return Page{}, fmt.Errorf("no usable launches in the response (%d skipped): %v", page.Skipped, firstErr)
	}
	return page, nil
}
