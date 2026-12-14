# Security policy

## Reporting a vulnerability

**Please don't open a public issue for security problems.**

Report them privately through GitHub:
**Security → Report a vulnerability** on this repo
([direct link](https://github.com/yashmouje/matrixify-insta/security/advisories/new)).

When you report, include what's affected (`setup.sh`, `docker-compose.yml`, the README's
instructions), how to reproduce it, and the impact. **Never include real cookies, cURL commands,
passwords, tokens or server addresses.** Redact them.

This is an experimental hobby project with no guaranteed response time or fixes. See the
disclaimer in the [README](README.md).

## Out of scope

Report these upstream instead:

- Bugs in the Instagram bridge: [mautrix/meta](https://github.com/mautrix/meta)
- Bugs in Synapse: [element-hq/synapse](https://github.com/element-hq/synapse/security)
- Bugs in Tailscale: [tailscale.com/security](https://tailscale.com/security)
- Instagram/Meta account actions (locks, bans): those come from Meta's Terms of Use, not a
  vulnerability. See the README's risk section.
