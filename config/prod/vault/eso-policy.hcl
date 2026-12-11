# PROD ESO read-only policy.
# Restricted to the dedicated integration smoke-test prefix.
# Expand only when an application secret path is explicitly approved.
path "secret/data/prod-eso-demo/*" {
  capabilities = ["read"]
}
