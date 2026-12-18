# Security

## What the app can do

HyperSpace needs the **Accessibility** permission and nothing else: it reads and posts input events and moves windows through the Accessibility API. It uses three private but long-stable interfaces, so it cannot be sandboxed ([docs/10](docs/10-permissions-troubleshooting-build.md#permissions)). The `launch` and shell actions run what your `config.json` says, as you.

## Reporting a vulnerability

Please do not open a public issue for a security problem. Use **Security -> Report a vulnerability** on the repository page (GitHub private reporting). If that is not available, open an issue that says only that you have a security report, without details.

Supported version: the latest release and `main`.
