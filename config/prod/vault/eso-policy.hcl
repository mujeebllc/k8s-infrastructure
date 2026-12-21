# PROD ESO read-only policy.
# Includes the dedicated integration smoke-test prefix and PostgreSQL credential.
# Add only explicitly approved application secret paths.
path "secret/data/prod-eso-demo/*" {
  capabilities = ["read"]
}

path "secret/data/prod/postgres" {
  capabilities = ["read"]
}
