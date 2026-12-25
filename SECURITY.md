# Security policy

## Reporting a vulnerability

**Do not open a public issue, pull request or discussion.** Report it privately with GitHub's private vulnerability
reporting: the repository's **Security** tab -> **Report a vulnerability** (a private security advisory).

Please include: the affected platform(s) and ClearPath version (About ClearPath), what an attacker can do, the steps
or a proof of concept, and whether it is already public. Do not include your own wallet's addresses or keys.

## Scope

In scope: ClearPath's own code (everything under `patches/brave/` that ClearPath adds or changes), a ClearPath default
or build switch that weakens a Chromium / Brave protection, and a name or site that ClearPath shows as verified when it
is not.

Out of scope (report upstream instead): Chromium bugs that are not specific to ClearPath
(https://bugs.chromium.org), Brave bugs in code ClearPath does not change (https://hackerone.com/brave), and the
contracts, registrars or gateways of a naming system.
