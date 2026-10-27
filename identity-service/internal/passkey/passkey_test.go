package passkey

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"net/http/httptest"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/fxamacker/cbor/v2"
	"github.com/gin-gonic/gin"
	"github.com/go-webauthn/webauthn/webauthn"
	"github.com/golang-jwt/jwt/v5"
	"github.com/service-marketplace/identity-service/internal/repository/postgres"
	"github.com/service-marketplace/shared-contracts/pkg/testdb"
	"golang.org/x/crypto/bcrypt"
)

func TestConfiguration(t *testing.T) {
	for _, tc := range []struct {
		rp, origins string
		dev, valid  bool
	}{
		{"", "", false, true}, {"localhost", "http://localhost:8080", true, true},
		{"localhost", "http://localhost:8080", false, false},
		{"login.example.com", "https://login.example.com", false, true},
		{"login.example.com", "https://evil.example", false, false},
		{"login.example.com", "http://login.example.com", false, false},
		{"login.example.com", "https://login.example.com/path", false, false},
		{"login.example.com", "android:apk-key-hash:bad", false, false},
		{"", "https://login.example.com", false, false},
	} {
		_, err := Configure(tc.rp, tc.origins, tc.dev)
		if (err == nil) != tc.valid {
			t.Errorf("%+v: %v", tc, err)
		}
	}
}
func TestDisabled(t *testing.T) {
	r := gin.New()
	New(nil, nil, nil, "").RegisterRoutes(r.Group("/auth"))
	for _, tc := range []struct {
		method, path string
		code         int
	}{{"GET", "/capabilities", 200}, {"POST", "/login/begin", 503}, {"POST", "/register/begin", 503}, {"GET", "", 503}} {
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(tc.method, "/auth/passkeys"+tc.path, nil))
		if w.Code != tc.code {
			t.Fatal(w.Code, w.Body.String())
		}
	}
}
func b64(b []byte) string { return base64.RawURLEncoding.EncodeToString(b) }
func jsonBytes(v any) []byte {
	b, err := json.Marshal(v)
	if err != nil {
		panic(err)
	}
	return b
}

type ceremony struct {
	ID      string         `json:"challenge_id"`
	Options map[string]any `json:"options"`
}

func call(r *gin.Engine, method, path, user string, body any) *httptest.ResponseRecorder {
	req := httptest.NewRequest(method, "/auth/passkeys"+path, bytes.NewReader(jsonBytes(body)))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-User-Id", user)
	req.Header.Set("X-Client-IP", "127.0.0.1")
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}
func begin(t *testing.T, r *gin.Engine, path, user string) ceremony {
	t.Helper()
	w := call(r, "POST", path, user, map[string]any{"password": "correct-password", "label": "Test device"})
	if w.Code != 200 {
		t.Fatalf("begin: %d %s", w.Code, w.Body.String())
	}
	var c ceremony
	json.Unmarshal(w.Body.Bytes(), &c)
	return c
}
func clientData(c ceremony, kind, origin string) []byte {
	return jsonBytes(map[string]any{"type": kind, "challenge": c.Options["challenge"], "origin": origin, "crossOrigin": false})
}
func authData(flags byte, count uint32) []byte {
	hash := sha256.Sum256([]byte("login.example.com"))
	data := append([]byte{}, hash[:]...)
	data = append(data, flags)
	data = binary.BigEndian.AppendUint32(data, count)
	return data
}
func registration(c ceremony, k *ecdsa.PrivateKey, id []byte, origin string, flags byte) map[string]any {
	pub, _ := cbor.Marshal(map[int]any{1: 2, 3: -7, -1: 1, -2: k.X.FillBytes(make([]byte, 32)), -3: k.Y.FillBytes(make([]byte, 32))})
	data := authData(flags|0x40, 0)
	data = append(data, make([]byte, 16)...)
	data = binary.BigEndian.AppendUint16(data, uint16(len(id)))
	data = append(data, id...)
	data = append(data, pub...)
	attestation, _ := cbor.Marshal(map[string]any{"fmt": "none", "authData": data, "attStmt": map[string]any{}})
	return map[string]any{"id": b64(id), "rawId": b64(id), "type": "public-key", "response": map[string]any{"clientDataJSON": b64(clientData(c, "webauthn.create", origin)), "attestationObject": b64(attestation), "transports": []string{"internal"}}}
}
func assertion(c ceremony, k *ecdsa.PrivateKey, id []byte, user, origin string, flags byte, count uint32) map[string]any {
	client := clientData(c, "webauthn.get", origin)
	auth := authData(flags, count)
	clientHash := sha256.Sum256(client)
	signed := append(append([]byte{}, auth...), clientHash[:]...)
	digest := sha256.Sum256(signed)
	sig, _ := ecdsa.SignASN1(rand.Reader, k, digest[:])
	return map[string]any{"id": b64(id), "rawId": b64(id), "type": "public-key", "response": map[string]any{"clientDataJSON": b64(client), "authenticatorData": b64(auth), "signature": b64(sig), "userHandle": b64([]byte(user))}}
}
func finish(r *gin.Engine, path, user string, c ceremony, credential map[string]any) *httptest.ResponseRecorder {
	return call(r, "POST", path, user, map[string]any{"challenge_id": c.ID, "credential": credential})
}

func TestCeremoniesWithSignedCredentials(t *testing.T) {
	db := testdb.Open(t)
	ctx := context.Background()
	migration, err := os.ReadFile("../../../database/migrations/000009_passkeys.up.sql")
	if err != nil {
		t.Fatal(err)
	}
	testdb.Exec(t, db, string(migration))
	hash, _ := bcrypt.GenerateFromPassword([]byte("correct-password"), bcrypt.MinCost)
	testdb.Exec(t, db, `UPDATE users SET email=id::text || '@example.com',full_name='Test user'`)
	testdb.Exec(t, db, `UPDATE users SET password_hash=$1 WHERE id=$2`, string(hash), testdb.Customer)
	web, err := Configure("login.example.com", "https://login.example.com", false)
	if err != nil {
		t.Fatal(err)
	}
	secret := strings.Repeat("s", 32)
	h := New(web, db, postgres.NewUserRepository(db), secret)
	r := gin.New()
	h.RegisterRoutes(r.Group("/auth"))
	key, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	id := make([]byte, 32)
	rand.Read(id)
	c := begin(t, r, "/register/begin", testdb.Customer)
	wrongUser := finish(r, "/register/finish", testdb.Other, c, registration(c, key, id, "https://login.example.com", 5))
	if wrongUser.Code == 201 {
		t.Fatal("challenge accepted for another user")
	}
	w := finish(r, "/register/finish", testdb.Customer, c, registration(c, key, id, "https://login.example.com", 5))
	if w.Code != 201 {
		t.Fatal("registration", w.Code, w.Body.String())
	}
	if finish(r, "/register/finish", testdb.Customer, c, registration(c, key, id, "https://login.example.com", 5)).Code == 201 {
		t.Fatal("registration replay")
	}
	c = begin(t, r, "/login/begin", "")
	cred := assertion(c, key, id, testdb.Customer, "https://login.example.com", 5, 1)
	w = finish(r, "/login/finish", "", c, cred)
	if w.Code != 200 {
		t.Fatal("login", w.Code, w.Body.String())
	}
	var session struct {
		Token string                    `json:"token"`
		User  struct{ ID, Role string } `json:"user"`
	}
	json.Unmarshal(w.Body.Bytes(), &session)
	token, err := jwt.Parse(session.Token, func(*jwt.Token) (any, error) { return []byte(secret), nil }, jwt.WithValidMethods([]string{"HS256"}), jwt.WithExpirationRequired())
	if err != nil || !token.Valid || session.User.ID != testdb.Customer || session.User.Role != "customer" {
		t.Fatal("invalid session", err)
	}
	if strings.Contains(w.Body.String(), "password_hash") {
		t.Fatal("password exposed")
	}
	if finish(r, "/login/finish", "", c, cred).Code == 200 {
		t.Fatal("login replay")
	}
	for _, scenario := range []string{"origin", "uv", "signature", "handle", "challenge", "expiry", "rp", "counter", "revoked"} {
		t.Run(scenario, func(t *testing.T) {
			testdb.Exec(t, db, `DELETE FROM passkey_rate_limits`)
			c := begin(t, r, "/login/begin", "")
			origin := "https://login.example.com"
			flags := byte(5)
			user := testdb.Customer
			signKey := key
			counter := uint32(2)
			switch scenario {
			case "origin":
				origin = "https://evil.example"
			case "uv":
				flags = 1
			case "signature":
				signKey, _ = ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
			case "handle":
				user = testdb.Other
			case "counter":
				counter = 1
			case "expiry":
				testdb.Exec(t, db, `UPDATE passkey_challenges SET expires_at=now()-interval '1 second' WHERE id=$1`, c.ID)
			case "revoked":
				testdb.Exec(t, db, `DELETE FROM passkey_credentials WHERE credential_id=$1`, id)
			}
			signedC := c
			if scenario == "challenge" {
				signedC.Options = map[string]any{"challenge": b64([]byte("different-challenge"))}
			}
			response := assertion(signedC, signKey, id, user, origin, flags, counter)
			if scenario == "rp" {
				data := authData(flags, counter)
				data[0] ^= 1
				response["response"].(map[string]any)["authenticatorData"] = b64(data)
			}
			if finish(r, "/login/finish", "", c, response).Code == 200 {
				t.Fatal("invalid authentication accepted")
			}
		})
	}
	// Revocation never re-inserts a credential during a stale login update.
	old := webauthn.Credential{ID: id}
	if h.store.update(ctx, testdb.Customer, &old, &old) == nil {
		t.Fatal("revoked credential updated")
	}
	testdb.Exec(t, db, `DELETE FROM passkey_rate_limits`)
	for _, scenario := range []string{"origin", "uv"} {
		c := begin(t, r, "/register/begin", testdb.Customer)
		origin := "https://login.example.com"
		flags := byte(5)
		if scenario == "origin" {
			origin = "https://evil.example"
		} else {
			flags = 1
		}
		if finish(r, "/register/finish", testdb.Customer, c, registration(c, key, id, origin, flags)).Code == 201 {
			t.Fatal("invalid registration accepted", scenario)
		}
	}
	testdb.Exec(t, db, `DELETE FROM passkey_rate_limits`)
	for i := 0; i < 6; i++ {
		w := call(r, "POST", "/register/begin", testdb.Customer, map[string]any{"password": "wrong", "label": "Device"})
		expected := 400
		if i == 5 {
			expected = 429
		}
		if w.Code != expected {
			t.Fatal("confirmation limit", i, w.Code)
		}
	}
}
func TestStoreAtomicChallengeAndLimits(t *testing.T) {
	db := testdb.Open(t)
	migration, err := os.ReadFile("../../../database/migrations/000009_passkeys.up.sql")
	if err != nil {
		t.Fatal(err)
	}
	testdb.Exec(t, db, string(migration))
	s := store{db}
	ctx := context.Background()
	id, err := s.saveChallenge(ctx, "login", "", "", &webauthn.SessionData{Challenge: "test", Expires: time.Now().Add(time.Minute)})
	if err != nil {
		t.Fatal(err)
	}
	var successes atomic.Int32
	var group sync.WaitGroup
	for i := 0; i < 10; i++ {
		group.Add(1)
		go func() {
			defer group.Done()
			if _, err := s.consume(ctx, id, "login", ""); err == nil {
				successes.Add(1)
			}
		}()
	}
	group.Wait()
	if successes.Load() != 1 {
		t.Fatal("challenge not single-use", successes.Load())
	}
	successes.Store(0)
	for i := 0; i < 10; i++ {
		group.Add(1)
		go func() {
			defer group.Done()
			if s.allow(ctx, "test", 3) {
				successes.Add(1)
			}
		}()
	}
	group.Wait()
	if successes.Load() != 3 {
		t.Fatal("non-atomic limit", successes.Load())
	}
}
