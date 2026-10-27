// Package passkey adds optional, self-hosted WebAuthn to existing ODG accounts.
package passkey

import (
	"encoding/base64"
	"fmt"
	"net/url"
	"strings"
	"time"

	"github.com/go-webauthn/webauthn/protocol"
	"github.com/go-webauthn/webauthn/webauthn"
)

// Empty settings disable passkeys. Localhost is exclusively for browser development;
// native Android/iOS still require a real associated HTTPS domain.
func Configure(rpID, origins string, localhost bool) (*webauthn.WebAuthn, error) {
	if rpID == "" && origins == "" {
		return nil, nil
	}
	if rpID == "" || origins == "" {
		return nil, fmt.Errorf("passkeys require both RP ID and origins")
	}
	if strings.ContainsAny(rpID, "/:* ") {
		return nil, fmt.Errorf("RP ID must be a hostname")
	}
	if rpID == "localhost" && !localhost {
		return nil, fmt.Errorf("localhost requires explicit development opt-in")
	}
	allowed := strings.Split(origins, ",")
	for i, origin := range allowed {
		origin = strings.TrimSpace(origin)
		allowed[i] = origin
		if strings.HasPrefix(origin, "android:apk-key-hash:") {
			hash, err := base64.RawURLEncoding.DecodeString(strings.TrimPrefix(origin, "android:apk-key-hash:"))
			if err != nil || len(hash) != 32 {
				return nil, fmt.Errorf("invalid Android signing hash")
			}
			continue
		}
		u, err := url.Parse(origin)
		if err != nil || u.User != nil || u.RawQuery != "" || u.Fragment != "" || u.Path != "" || u.Host == "" {
			return nil, fmt.Errorf("invalid passkey origin")
		}
		if u.Scheme != "https" && !(localhost && rpID == "localhost" && u.Scheme == "http" && u.Hostname() == "localhost") {
			return nil, fmt.Errorf("passkey origins require HTTPS")
		}
		if u.Hostname() != rpID && !strings.HasSuffix(u.Hostname(), "."+rpID) {
			return nil, fmt.Errorf("origin must belong to RP ID")
		}
	}
	timeout := webauthn.TimeoutConfig{Enforce: true, Timeout: 5 * time.Minute, TimeoutUVD: 5 * time.Minute}
	return webauthn.New(&webauthn.Config{
		RPID: rpID, RPDisplayName: "ODG", RPOrigins: allowed,
		RPTopOriginVerificationMode: protocol.TopOriginExplicitVerificationMode,
		AttestationPreference:       protocol.PreferNoAttestation,
		AuthenticatorSelection:      protocol.AuthenticatorSelection{ResidentKey: protocol.ResidentKeyRequirementRequired, UserVerification: protocol.VerificationRequired},
		Timeouts:                    webauthn.TimeoutsConfig{Login: timeout, Registration: timeout},
	})
}
