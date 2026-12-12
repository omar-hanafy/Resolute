# Security policy

## Report a vulnerability privately

Use [GitHub private vulnerability reporting](https://github.com/omar-hanafy/Resolute/security/advisories/new). Private reporting is enabled for this repository. Do not include exploit details, credentials or sensitive diagnostics in a public issue.

Include the affected version or commit, macOS version, reproduction steps, expected and actual behavior, and the impact. Redact personal paths and display identifiers from logs. Ordinary bugs belong in [Issues](https://github.com/omar-hanafy/Resolute/issues).

## Supported versions and boundaries

Security fixes target the latest source on `main` and the latest release. Earlier versions, including the 0.3.0 beta, have no promised backports, and there is no response-time guarantee.

Mode switching and administrator-approved override changes affect display configuration. Follow the recovery guidance and [validation limits](docs/production-readiness.md).

From 0.4.0 on, release binaries are signed with a Developer ID certificate and notarized by Apple. The disk image that carries the app is not signed itself, so check a download against the release's `SHA256SUMS`. The 0.3.0 beta binaries are ad hoc signed and not notarized. Source builds are ad hoc signed for local use. Notarization means Apple scanned that build; it is not evidence of complete hardware coverage.
