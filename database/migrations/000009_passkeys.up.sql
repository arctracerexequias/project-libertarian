CREATE TABLE passkey_credentials (
    credential_id BYTEA PRIMARY KEY,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    credential JSONB NOT NULL,
    label TEXT NOT NULL CHECK (length(label) BETWEEN 1 AND 80),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_used_at TIMESTAMPTZ
);
CREATE INDEX passkey_credentials_user ON passkey_credentials(user_id);
CREATE TABLE passkey_challenges (
    id UUID PRIMARY KEY,
    purpose TEXT NOT NULL CHECK (purpose IN ('register', 'login')),
    user_id UUID REFERENCES users(id) ON DELETE CASCADE,
    session JSONB NOT NULL,
    label TEXT NOT NULL DEFAULT '',
    expires_at TIMESTAMPTZ NOT NULL,
    CHECK ((purpose = 'register' AND user_id IS NOT NULL) OR (purpose = 'login' AND user_id IS NULL))
);
CREATE INDEX passkey_challenges_expiry ON passkey_challenges(expires_at);
CREATE TABLE passkey_rate_limits (
    key TEXT NOT NULL,
    bucket_start TIMESTAMPTZ NOT NULL,
    attempts INTEGER NOT NULL,
    PRIMARY KEY (key, bucket_start)
);
