# ESO can read only the dedicated DEV integration-test path.
path "secret/data/eso-demo/*" {
  capabilities = ["read"]
}

# PostgreSQL DEV credentials: read only this single KV v2 secret.
path "secret/data/dev/postgres" {
  capabilities = ["read"]
}
