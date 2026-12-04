# Security policy

Chirkut reads sensitive things: coding agents' permission prompts, message banners through
Accessibility, the calendar, and API keys kept in the Keychain. Security reports are taken
seriously.

## Report a problem privately

Use GitHub's private reporting: **Security, Report a vulnerability** on this repository
([direct link](../../security/advisories/new)). Do not open a public issue.

Please include what you found, how to reproduce it, and what an attacker could do with it.
You will get an answer within a week. Fixes ship in the next release, and you are credited
in the release notes unless you prefer not to be.

## In scope

- Anything that lets another app or a web page approve an agent's command, read message
  banners, or reach the hook socket.
- API keys leaving the Keychain, or showing up in logs or crash reports.
- Data sent anywhere other than what the settings describe.

## Supported versions

Only the latest release gets security fixes.
