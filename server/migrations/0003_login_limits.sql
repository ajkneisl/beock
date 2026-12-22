-- Failed password logins per email, for a per-account lockout that holds across Cloudflare
-- locations (the rate-limit binding only counts per location).
CREATE TABLE login_failures (
  email TEXT PRIMARY KEY,
  count INTEGER NOT NULL,
  window_start INTEGER NOT NULL
);
