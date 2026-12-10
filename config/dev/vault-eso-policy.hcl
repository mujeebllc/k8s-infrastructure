# ESO can read only the dedicated DEV integration-test path.
path "secret/data/eso-demo/*" {
  capabilities = ["read"]
}
