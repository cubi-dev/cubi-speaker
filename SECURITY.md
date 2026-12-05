# Security policy

## Supported versions

Only the latest release gets security fixes.

| Version | Supported |
|---|---|
| 0.1.x | Yes |

## Report a vulnerability

Do not open a public issue for a security problem.

Report it privately through GitHub: open the [Security tab](https://github.com/cubi-dev/cubi-speaker/security) of this repository and click "Report a vulnerability". If that button is missing, email the maintainer at the address on the [cubi-dev GitHub profile](https://github.com/cubi-dev).

Please include:

- What an attacker can do, and what they need first, such as being on the same Wi-Fi network.
- Steps to reproduce, with the macOS version, the cubi speaker version, and the Shairport Sync version (`shairport-sync -V`).
- Any proof of concept or log output.

You should get a reply within 7 days. The maintainer will tell you whether the report is accepted, work on a fix, and credit you in the release notes unless you ask not to be named.

## Scope

cubi speaker starts [Shairport Sync](https://github.com/mikebrady/shairport-sync) and plays the audio it receives. Report bugs in Shairport Sync itself to that project. Bugs in how cubi speaker configures, starts, or talks to Shairport Sync belong here, for example:

- The speaker password leaking through the config file, logs, or process arguments.
- The app trusting metadata or audio from the network in a way that crashes it or runs code.
- File permission problems in the app's support folder.

The app is signed ad hoc and not notarized. That is a known limitation, not a vulnerability.
