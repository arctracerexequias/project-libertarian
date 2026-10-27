package passkey

import (
	"context"
	"encoding/json"
	"errors"
	"time"

	"github.com/go-webauthn/webauthn/webauthn"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgxpool"
)

var errInvalid = errors.New("invalid or expired passkey request")

type challenge struct {
	Session webauthn.SessionData
	Label   string
}
type keyInfo struct {
	ID         string     `json:"id"`
	Label      string     `json:"label"`
	CreatedAt  time.Time  `json:"created_at"`
	LastUsedAt *time.Time `json:"last_used_at"`
}
type store struct{ db *pgxpool.Pool }

func (s store) allow(ctx context.Context, key string, limit int) bool {
	var attempts int
	err := s.db.QueryRow(ctx, `INSERT INTO passkey_rate_limits(key,bucket_start,attempts) VALUES($1,date_trunc('minute',now()),1)
 ON CONFLICT(key,bucket_start) DO UPDATE SET attempts=passkey_rate_limits.attempts+1
 WHERE passkey_rate_limits.attempts < $2 RETURNING attempts`, key, limit).Scan(&attempts)
	return err == nil && attempts <= limit
}
func (s store) saveChallenge(ctx context.Context, purpose, userID, label string, session *webauthn.SessionData) (string, error) {
	data, err := json.Marshal(session)
	if err != nil {
		return "", err
	}
	id := uuid.NewString()
	_, err = s.db.Exec(ctx, `INSERT INTO passkey_challenges(id,purpose,user_id,label,session,expires_at) VALUES($1,$2,NULLIF($3,'')::uuid,$4,$5,now()+interval '5 minutes')`, id, purpose, userID, label, data)
	return id, err
}

// DELETE RETURNING is atomic: even simultaneous finish requests cannot reuse a challenge.
func (s store) consume(ctx context.Context, id, purpose, userID string) (challenge, error) {
	var out challenge
	var data []byte
	if _, err := uuid.Parse(id); err != nil {
		return out, errInvalid
	}
	err := s.db.QueryRow(ctx, `DELETE FROM passkey_challenges WHERE id=$1 AND purpose=$2 AND COALESCE(user_id::text,'')=$3 AND expires_at>now() RETURNING session,label`, id, purpose, userID).Scan(&data, &out.Label)
	if err != nil {
		return out, errInvalid
	}
	err = json.Unmarshal(data, &out.Session)
	return out, err
}
func (s store) credentials(ctx context.Context, userID string) ([]webauthn.Credential, error) {
	rows, err := s.db.Query(ctx, `SELECT credential FROM passkey_credentials WHERE user_id=$1`, userID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []webauthn.Credential{}
	for rows.Next() {
		var data []byte
		var c webauthn.Credential
		if err = rows.Scan(&data); err != nil {
			return nil, err
		}
		if err = json.Unmarshal(data, &c); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}
func (s store) add(ctx context.Context, userID, label string, c *webauthn.Credential) error {
	tx, err := s.db.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	// Serialize the per-account credential limit, including concurrent enrollments.
	var locked string
	if err = tx.QueryRow(ctx, `SELECT id FROM users WHERE id=$1 FOR UPDATE`, userID).Scan(&locked); err != nil {
		return err
	}
	var count int
	if err = tx.QueryRow(ctx, `SELECT count(*) FROM passkey_credentials WHERE user_id=$1`, userID).Scan(&count); err != nil {
		return err
	}
	if count >= 10 {
		return errors.New("passkey limit reached")
	}
	data, err := json.Marshal(c)
	if err != nil {
		return err
	}
	if _, err = tx.Exec(ctx, `INSERT INTO passkey_credentials(credential_id,user_id,credential,label) VALUES($1,$2,$3,$4)`, c.ID, userID, data, label); err != nil {
		return err
	}
	return tx.Commit(ctx)
}
func (s store) update(ctx context.Context, userID string, old, new *webauthn.Credential) error {
	before, err := json.Marshal(old)
	if err != nil {
		return err
	}
	after, err := json.Marshal(new)
	if err != nil {
		return err
	}
	tag, err := s.db.Exec(ctx, `UPDATE passkey_credentials SET credential=$1,last_used_at=now() WHERE credential_id=$2 AND user_id=$3 AND credential=$4::jsonb`, after, new.ID, userID, before)
	if err != nil {
		return err
	}
	if tag.RowsAffected() != 1 {
		return errInvalid
	}
	return nil
}
func (s store) cleanup(ctx context.Context) {
	s.db.Exec(ctx, `DELETE FROM passkey_challenges WHERE expires_at<=now()`)
	s.db.Exec(ctx, `DELETE FROM passkey_rate_limits WHERE bucket_start<now()-interval '10 minutes'`)
}
