package main

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

const (
	// Apple wants a provider token to be used for at least 20 minutes and at most an hour.
	providerTokenAge = 45 * time.Minute
	// pushLife is how long Apple keeps trying to reach a phone that is off.
	pushLife = 12 * time.Hour
)

// APNs sends notifications through Apple's push service.
type APNs struct {
	client  *http.Client
	baseURL string
	topic   string
	teamID  string
	keyID   string
	key     *ecdsa.PrivateKey

	token   string
	tokenAt time.Time
}

// newAPNs reads the one key file that matches a pattern. Apple names it AuthKey_<key ID>.p8.
func newAPNs(pattern, teamID, topic, baseURL string) (*APNs, error) {
	files, err := filepath.Glob(pattern)
	if err != nil {
		return nil, err
	}
	if len(files) != 1 {
		return nil, fmt.Errorf("%d push keys match %s, expected one", len(files), pattern)
	}
	keyID := strings.TrimSuffix(strings.TrimPrefix(filepath.Base(files[0]), "AuthKey_"), ".p8")
	data, err := os.ReadFile(files[0])
	if err != nil {
		return nil, err
	}
	block, _ := pem.Decode(data)
	if block == nil {
		return nil, errors.New("the push key is not a PEM file")
	}
	parsed, err := x509.ParsePKCS8PrivateKey(block.Bytes)
	if err != nil {
		return nil, err
	}
	key, ok := parsed.(*ecdsa.PrivateKey)
	if !ok {
		return nil, errors.New("the push key has the wrong type")
	}
	if teamID == "" {
		return nil, errors.New("APNS_TEAM_ID is not set")
	}
	return &APNs{
		client: &http.Client{Timeout: 20 * time.Second}, baseURL: baseURL,
		topic: topic, teamID: teamID, keyID: keyID, key: key,
	}, nil
}

// Send implements Sender.
func (a *APNs) Send(ctx context.Context, token string, push Push, now time.Time) error {
	body, err := json.Marshal(map[string]any{
		"aps": map[string]any{
			"alert":     map[string]string{"title": push.Title, "body": push.Body},
			"sound":     "default",
			"thread-id": push.LaunchID,
			// Wakes the app, so that it moves its own reminder.
			"content-available": 1,
		},
		"launch": push.LaunchID,
	})
	if err != nil {
		return err
	}
	provider, err := a.providerToken(now)
	if err != nil {
		return err
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, a.baseURL+"/3/device/"+token, bytes.NewReader(body))
	if err != nil {
		return err
	}
	request.Header.Set("Authorization", "bearer "+provider)
	request.Header.Set("apns-topic", a.topic)
	request.Header.Set("apns-push-type", "alert")
	request.Header.Set("apns-priority", "10")
	request.Header.Set("apns-expiration", strconv.FormatInt(now.Add(pushLife).Unix(), 10))
	// Newer news about a launch takes the place of older news.
	request.Header.Set("apns-collapse-id", push.LaunchID)

	response, err := a.client.Do(request)
	if err != nil {
		// The error would name the address, which holds the phone's token.
		return errors.New("could not reach Apple's push service")
	}
	defer response.Body.Close()
	if response.StatusCode == http.StatusOK {
		return nil
	}
	var failure struct {
		Reason string `json:"reason"`
	}
	json.NewDecoder(io.LimitReader(response.Body, 4096)).Decode(&failure)
	switch {
	case response.StatusCode == http.StatusGone, failure.Reason == "BadDeviceToken", failure.Reason == "DeviceTokenNotForTopic":
		return errGone
	case response.StatusCode == http.StatusForbidden:
		a.token = ""
		return fmt.Errorf("apple refused the push key: %s", failure.Reason)
	case response.StatusCode == http.StatusTooManyRequests, response.StatusCode >= 500:
		return fmt.Errorf("apple answered %d %s", response.StatusCode, failure.Reason)
	}
	return fmt.Errorf("%w: %d %s", errRejected, response.StatusCode, failure.Reason)
}

// providerToken is the signed token that proves who is sending.
func (a *APNs) providerToken(now time.Time) (string, error) {
	if a.token != "" && now.Sub(a.tokenAt) < providerTokenAge {
		return a.token, nil
	}
	header, err := json.Marshal(map[string]string{"alg": "ES256", "kid": a.keyID})
	if err != nil {
		return "", err
	}
	claims, err := json.Marshal(map[string]any{"iss": a.teamID, "iat": now.Unix()})
	if err != nil {
		return "", err
	}
	encode := base64.RawURLEncoding.EncodeToString
	unsigned := encode(header) + "." + encode(claims)
	digest := sha256.Sum256([]byte(unsigned))
	r, s, err := ecdsa.Sign(rand.Reader, a.key, digest[:])
	if err != nil {
		return "", err
	}
	signature := make([]byte, 64)
	r.FillBytes(signature[:32])
	s.FillBytes(signature[32:])
	a.token, a.tokenAt = unsigned+"."+encode(signature), now
	return a.token, nil
}
