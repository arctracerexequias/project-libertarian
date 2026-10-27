package passkey

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/go-webauthn/webauthn/webauthn"
	"github.com/golang-jwt/jwt/v5"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/service-marketplace/identity-service/internal/domain"
	"github.com/service-marketplace/shared-contracts/pkg/middleware"
	"golang.org/x/crypto/bcrypt"
)

type account struct {
	*domain.User
	keys []webauthn.Credential
}

func (u *account) WebAuthnID() []byte                         { return []byte(u.ID) }
func (u *account) WebAuthnName() string                       { return u.Email }
func (u *account) WebAuthnDisplayName() string                { return u.FullName }
func (u *account) WebAuthnCredentials() []webauthn.Credential { return u.keys }

type Handler struct {
	web    *webauthn.WebAuthn
	store  store
	users  domain.UserRepository
	jwtKey []byte
}

func New(web *webauthn.WebAuthn, db *pgxpool.Pool, users domain.UserRepository, jwtKey string) *Handler {
	return &Handler{web: web, store: store{db}, users: users, jwtKey: []byte(jwtKey)}
}
func (h *Handler) RegisterRoutes(auth *gin.RouterGroup) {
	auth.GET("/passkeys/capabilities", func(c *gin.Context) {
		c.Header("Cache-Control", "no-store")
		c.JSON(200, gin.H{"enabled": h.web != nil})
	})
	group := auth.Group("/passkeys", h.guard)
	group.POST("/login/begin", h.beginLogin)
	group.POST("/login/finish", h.finishLogin)
	group.GET("", h.list)
	group.POST("/register/begin", h.beginRegistration)
	group.POST("/register/finish", h.finishRegistration)
	group.POST("/remove", h.remove)
}
func (h *Handler) Cleanup(ctx context.Context) {
	if h.web == nil {
		return
	}
	ticker := time.NewTicker(time.Minute)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			cleanupCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
			h.store.cleanup(cleanupCtx)
			cancel()
		}
	}
}
func (h *Handler) guard(c *gin.Context) {
	c.Header("Cache-Control", "no-store")
	if h.web == nil {
		c.AbortWithStatusJSON(503, gin.H{"error": "Passkeys are not enabled yet"})
		return
	}
	c.Request.Body = http.MaxBytesReader(c.Writer, c.Request.Body, 64<<10)
	// X-Client-IP is overwritten by the gateway, never accepted from the app.
	sum := sha256.Sum256([]byte(c.GetHeader("X-Client-IP")))
	if !h.store.allow(c.Request.Context(), "ip:"+hex.EncodeToString(sum[:]), 60) || !h.store.allow(c.Request.Context(), "global", 600) {
		c.Header("Retry-After", "60")
		c.AbortWithStatusJSON(429, gin.H{"error": "Too many attempts. Try again in a minute."})
		return
	}
	c.Next()
}
func invalid(c *gin.Context) {
	c.JSON(400, gin.H{"error": "Passkey request failed or expired. Please try again."})
}
func (h *Handler) current(c *gin.Context) (*account, error) {
	id := middleware.GetUserID(c)
	if id == "" {
		return nil, errInvalid
	}
	user, err := h.users.GetByID(c.Request.Context(), id)
	if err != nil {
		return nil, err
	}
	keys, err := h.store.credentials(c.Request.Context(), id)
	if err != nil {
		return nil, err
	}
	return &account{user, keys}, nil
}
func (h *Handler) confirm(c *gin.Context, u *account, password string) bool {
	if !h.store.allow(c.Request.Context(), "confirm:"+u.ID, 5) {
		c.Header("Retry-After", "60")
		c.JSON(429, gin.H{"error": "Too many attempts. Try again in a minute."})
		return false
	}
	var passwordHash string
	err := h.store.db.QueryRow(c.Request.Context(), "SELECT password_hash FROM users WHERE id=$1", u.ID).Scan(&passwordHash)
	if err != nil || bcrypt.CompareHashAndPassword([]byte(passwordHash), []byte(password)) != nil {
		c.JSON(400, gin.H{"error": "Password confirmation failed"})
		return false
	}
	return true
}
func (h *Handler) beginRegistration(c *gin.Context) {
	var req struct {
		Password string `json:"password"`
		Label    string `json:"label"`
	}
	if c.ShouldBindJSON(&req) != nil {
		invalid(c)
		return
	}
	req.Label = strings.TrimSpace(req.Label)
	if req.Label == "" || len([]rune(req.Label)) > 80 {
		c.JSON(400, gin.H{"error": "Enter a passkey name of 1–80 characters"})
		return
	}
	u, err := h.current(c)
	if err != nil {
		invalid(c)
		return
	}
	if !h.confirm(c, u, req.Password) {
		return
	}
	if len(u.keys) >= 10 {
		c.JSON(400, gin.H{"error": "Remove an existing passkey before adding another"})
		return
	}
	options, session, err := h.web.BeginRegistration(u, webauthn.WithExclusions(webauthn.Credentials(u.keys).CredentialDescriptors()))
	if err != nil {
		invalid(c)
		return
	}
	id, err := h.store.saveChallenge(c.Request.Context(), "register", u.ID, req.Label, session)
	if err != nil {
		invalid(c)
		return
	}
	c.JSON(200, gin.H{"challenge_id": id, "options": options.Response})
}

type finishRequest struct {
	ID         string          `json:"challenge_id"`
	Credential json.RawMessage `json:"credential"`
}

func responseRequest(c *gin.Context, data []byte) *http.Request {
	r := c.Request.Clone(c.Request.Context())
	r.Body = io.NopCloser(bytes.NewReader(data))
	return r
}
func (h *Handler) finishRegistration(c *gin.Context) {
	var req finishRequest
	if c.ShouldBindJSON(&req) != nil {
		invalid(c)
		return
	}
	u, err := h.current(c)
	if err != nil {
		invalid(c)
		return
	}
	challenge, err := h.store.consume(c.Request.Context(), req.ID, "register", u.ID)
	if err != nil {
		invalid(c)
		return
	}
	cred, err := h.web.FinishRegistration(u, challenge.Session, responseRequest(c, req.Credential))
	if err != nil {
		invalid(c)
		return
	}
	if err = h.store.add(c.Request.Context(), u.ID, challenge.Label, cred); err != nil {
		invalid(c)
		return
	}
	c.JSON(201, gin.H{"message": "Passkey added"})
}
func (h *Handler) beginLogin(c *gin.Context) {
	options, session, err := h.web.BeginDiscoverableLogin()
	if err != nil {
		invalid(c)
		return
	}
	id, err := h.store.saveChallenge(c.Request.Context(), "login", "", "", session)
	if err != nil {
		invalid(c)
		return
	}
	c.JSON(200, gin.H{"challenge_id": id, "options": options.Response})
}
func (h *Handler) finishLogin(c *gin.Context) {
	var req finishRequest
	if c.ShouldBindJSON(&req) != nil {
		invalid(c)
		return
	}
	challenge, err := h.store.consume(c.Request.Context(), req.ID, "login", "")
	if err != nil {
		invalid(c)
		return
	}
	var resolved *account
	var original *webauthn.Credential
	lookup := func(rawID, userHandle []byte) (webauthn.User, error) {
		var id string
		if err := h.store.db.QueryRow(c.Request.Context(), `SELECT user_id FROM passkey_credentials WHERE credential_id=$1`, rawID).Scan(&id); err != nil {
			return nil, errInvalid
		}
		if !bytes.Equal([]byte(id), userHandle) {
			return nil, errInvalid
		}
		user, err := h.users.GetByID(c.Request.Context(), id)
		if err != nil {
			return nil, errInvalid
		}
		keys, err := h.store.credentials(c.Request.Context(), id)
		if err != nil {
			return nil, errInvalid
		}
		for _, key := range keys {
			if bytes.Equal(key.ID, rawID) {
				copy := key
				original = &copy
			}
		}
		if original == nil {
			return nil, errInvalid
		}
		resolved = &account{user, keys}
		return resolved, nil
	}
	_, cred, err := h.web.FinishPasskeyLogin(lookup, challenge.Session, responseRequest(c, req.Credential))
	if err != nil || resolved == nil || cred.Authenticator.CloneWarning {
		invalid(c)
		return
	}
	// CAS preserves revocation and prevents overwriting concurrent counter changes.
	if err = h.store.update(c.Request.Context(), resolved.ID, original, cred); err != nil {
		invalid(c)
		return
	}
	token := jwt.NewWithClaims(jwt.SigningMethodHS256, jwt.MapClaims{"sub": resolved.ID, "role": resolved.Role, "exp": time.Now().Add(24 * time.Hour).Unix()})
	signed, err := token.SignedString(h.jwtKey)
	if err != nil {
		invalid(c)
		return
	}
	c.JSON(200, gin.H{"token": signed, "user": resolved.User})
}
func (h *Handler) list(c *gin.Context) {
	id := middleware.GetUserID(c)
	if id == "" {
		invalid(c)
		return
	}
	rows, err := h.store.db.Query(c.Request.Context(), `SELECT credential_id,label,created_at,last_used_at FROM passkey_credentials WHERE user_id=$1 ORDER BY created_at`, id)
	if err != nil {
		invalid(c)
		return
	}
	defer rows.Close()
	result := []keyInfo{}
	for rows.Next() {
		var raw []byte
		var key keyInfo
		if err = rows.Scan(&raw, &key.Label, &key.CreatedAt, &key.LastUsedAt); err != nil {
			invalid(c)
			return
		}
		key.ID = base64.RawURLEncoding.EncodeToString(raw)
		result = append(result, key)
	}
	if rows.Err() != nil {
		invalid(c)
		return
	}
	c.JSON(200, result)
}
func (h *Handler) remove(c *gin.Context) {
	var req struct {
		ID       string `json:"id"`
		Password string `json:"password"`
	}
	if c.ShouldBindJSON(&req) != nil {
		invalid(c)
		return
	}
	raw, err := base64.RawURLEncoding.DecodeString(req.ID)
	if err != nil || len(raw) == 0 {
		invalid(c)
		return
	}
	u, err := h.current(c)
	if err != nil {
		invalid(c)
		return
	}
	if !h.confirm(c, u, req.Password) {
		return
	}
	tag, err := h.store.db.Exec(c.Request.Context(), `DELETE FROM passkey_credentials WHERE credential_id=$1 AND user_id=$2`, raw, u.ID)
	if err != nil || tag.RowsAffected() != 1 {
		invalid(c)
		return
	}
	c.JSON(200, gin.H{"message": "Passkey removed"})
}
