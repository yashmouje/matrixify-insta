# matrixify

![status: experimental](https://img.shields.io/badge/status-experimental-orange)

> [!WARNING]
> **Experimental.** This is a personal hobby project, tested on a single setup. Expect rough
> edges and breaking changes, and don't rely on it for anything important.

Your Instagram DMs in any Matrix app (Element, FluffyChat, Cinny, …), served from a
Matrix homeserver **you** run, reachable **only over your Tailscale network**.

One script sets up:

- **Synapse** (Matrix homeserver) + **Postgres**, in Docker
- **mautrix-instagram**, the open-source Instagram bridge from [mautrix](https://github.com/mautrix/meta)
  (the new Go bridge introduced in July 2026, not the archived Python one)
- **Tailscale Serve** for HTTPS, with no public ports, no domain and no federation (default),
  **or** a public domain with **Caddy** for automatic HTTPS (`--public`)

> [!CAUTION]
> **Read [Disclaimer & risks](#disclaimer--risks) before using this.** The bridge logs into
> Instagram as you through an unofficial client. That breaks Meta's Terms of Use and **can get
> your account locked, suspended or banned.** You use this entirely at your own risk.
> **[Read the code](#read-the-code-before-you-run-it) before you run it.** It handles your private messages.

---

## Tailscale or public?

| | **Tailscale (default)** | **Public (`--public your.domain`)** |
|---|---|---|
| Who can reach the server | Only devices on your tailnet | Anyone on the internet (still needs your password) |
| Open ports | None | 80 and 443 |
| Needs | Tailscale on every device you chat from | A domain + DNS A record, firewall changes |
| Attack surface | Tiny | Real: bots will scan and probe it |
| Push notifications | May be delayed/unreliable | Work normally |
| Recommended for | Almost everyone | People comfortable running a public server |

**If you aren't sure, use Tailscale.** Public mode puts a login page on the internet, so a weak
password, a missed update or a misconfiguration becomes everyone's problem, not just yours.
Federation stays **off** in both modes. This is a personal bridge server, not a public Matrix server.

## Requirements

- A Linux server (tested on Ubuntu 26.04 arm64; a free Oracle Cloud ARM instance works)
- Docker with the Compose v2 plugin (`sudo apt install docker.io docker-compose-v2`)
- **Tailscale mode:** Tailscale, logged in, with **MagicDNS** and **HTTPS certificates / Serve**
  enabled for your tailnet ([admin console → DNS](https://login.tailscale.com/admin/dns))
- **Public mode:** a domain with an A record pointing at the server, and TCP 80 + TCP/UDP 443
  allowed in your cloud firewall (the script prints the steps)

> [!WARNING]
> **Docker skips your server's own firewall.** A port Docker publishes on `0.0.0.0` (e.g.
> `"3001:3001"`) usually goes **around** `iptables`/`ufw` INPUT rules, so your **cloud firewall**
> (OCI security list, AWS security group, …) is often the only thing protecting it. Before you open
> 80/443 or loosen the cloud firewall, run `sudo docker ps` and check for **other** containers
> published on `0.0.0.0`. Bind them to `127.0.0.1` or your Tailscale IP, or they become public too.
> This repo only publishes Synapse on `127.0.0.1`.
- `sudo` access, `python3`, `openssl`, `curl`
- Tailscale mode: each device you chat from must be on your tailnet

## Read the code before you run it

> [!IMPORTANT]
> **Review everything in this repo before running it.** It runs with `sudo`, installs software
> on your server, and ends up holding your **Instagram session and all your DMs**. Don't run code
> that handles your private messages just because a README told you to, this one included.

It's small on purpose, so a review takes about 10 minutes:

| File | What to check |
|---|---|
| `setup.sh` | Every command it runs with `sudo`; that it only writes inside `--dir`; that nothing is sent anywhere except the image pulls (Docker Hub, `dock.mau.dev`) and, in public mode, one IP lookup (`ifconfig.me`) |
| `docker-compose.yml` | Which images run, which ports get published (only `127.0.0.1:8008`, plus 80/443 in public mode) |
| `Caddyfile` | Public mode only: that only `/_matrix/*` and `/_synapse/client/*` get proxied |

Also:

- **Check the upstream projects.** The real work is done by
  [mautrix/meta](https://github.com/mautrix/meta) (the bridge) and
  [Synapse](https://github.com/element-hq/synapse). This repo trusts their images. Decide whether you do.
- **Pin what you reviewed.** Clone a specific commit, not whatever `main` is today, and re-review
  before pulling updates. That goes for forks too, since anyone can fork this and add something nasty.
- **Never pipe it into a shell** (`curl … | bash`). Clone, read, then run.
- If you don't understand what a part does, don't run it until you do, or ask someone you trust
  to review it. Don't paste your secrets in while asking.

## Install

```bash
git clone https://github.com/yashmouje/matrixify-insta.git && cd matrixify-insta
less setup.sh docker-compose.yml Caddyfile   # read it first (see above)
./setup.sh                              # Tailscale-only (recommended)
./setup.sh --public matrix.example.com  # public, via Caddy + Let's Encrypt (experimental)
```

> [!NOTE]
> **Public mode is experimental.** Its configs are validated, but it hasn't been run end to end
> with a real domain yet. Tailscale mode is the tested path.

Options: `--dir`, `--server-name`, `--user`, `--port`, `--ig-image`, `--no-serve`, `--public` (`./setup.sh --help`).

When it finishes it prints your homeserver URL (`https://<machine>.<tailnet>.ts.net`, or your domain). Your
password is saved in `~/matrix/admin-password`.

## Connect Instagram

1. In a Matrix client (on a tailnet device, in Tailscale mode), sign in with **custom homeserver**
   `https://<machine>.<tailnet>.ts.net` (or `https://your.domain`), using your username and the password from `admin-password`.
   **Change the password straight away** in Settings → Account.
2. **Open the Instagram app on your phone** so you can approve "Was this you?" prompts.
3. Start a chat with `@instagrambot:<your server name>` and send `login instagram`.
4. In a desktop browser logged into instagram.com: DevTools → **Network** → reload → right-click
   any `graphql` request → **Copy → Copy as cURL**. Paste the **whole** command to the bot.
5. Your chats appear in an *Instagram* space. If the bot doesn't delete your cURL message, delete it yourself.

> [!WARNING]
> **The cURL command is your logged-in Instagram session.** Its `cookie:` header (especially
> `sessionid`) works like your password **and skips your password and 2FA entirely**. Anyone
> who gets it is logged in as you, from anywhere, until that session ends. Handle it like a password.

### Pasting the cURL / cookies safely

**Paste it in exactly one place:** a direct chat with `@instagrambot:<your server name>`, while
signed into **your own** server. Before pasting, check that:

- the bot's full ID ends in **your** server name, not `matrix.org`, `beeper.com` or anything
  else (anyone can create a user that is *displayed* as "Instagram bridge bot")
- it's a **one-on-one** chat with only you and the bot, not a group or a room
- you're in the right account or window if your client has several (e.g. a second Element profile)

**Never paste it into:**

- any other Matrix room or DM, any other account, or a bridge bot on someone else's server
- other chat apps, email, notes apps or cloud documents
- AI assistants or chatbots (including when asking for help with this setup)
- GitHub issues, Discord or Reddit help threads, or pastebins. **Redact it first**, every time
- screenshots or screen shares. The cookie line is visible in DevTools too
- shell commands or scripts, where it ends up in shell history; or any file committed to git

**Also watch out for:**

- **Clipboard managers and clipboard sync** (Universal Clipboard, Windows clipboard history, Raycast,
  etc.) can keep a copy. Clear the entry, or copy something else straight after pasting.
- **Browser extensions** can read DevTools and cookies. Do this in a clean browser profile if you have
  extensions you don't fully trust.
- **Only use your own computer** for this step, not a shared or work machine.
- **Pasted to the wrong place?** Delete the message. Deleting doesn't undo the leak, though:
  anyone who saw it, or any server that stored it, may still have it. Then end the session (below).

**What a leaked cookie can lead to:** someone reading all your DMs, messaging as you, posting,
changing your email or password, locking you out, and getting your account banned for their
behaviour. Because the session skips 2FA, your 2FA won't stop them.

**How to kill a leaked session:** Instagram → Settings → Accounts Center → Password and security →
**Where you're logged in** → log out the session(s) you don't recognise, or all of them. Then
change your password. That makes the leaked cookies useless. Your bridge is logged out too, so
log in again with a fresh cURL.

Tips: in Element Desktop you can run a second account with
`open -n -a Element --args --profile matrixify` (macOS). On mobile, FluffyChat supports multiple accounts.

## Maintenance

```bash
cd ~/matrix
sudo docker compose logs -f instagram         # watch the bridge
# update: change IG_IMAGE in .env to the newest ig-vXX.YY tag from
# https://github.com/mautrix/meta/releases, then:
sudo docker compose pull && sudo docker compose up -d
```

Instagram changes often, and the bridge breaks when it does. Keeping the image current is your job.

**Back up** `~/matrix` (especially `synapse/*.signing.key`, `postgres/`, `.env`). Losing it means
losing your chat history and encryption keys on the server.

**Uninstall:** `cd ~/matrix && sudo docker compose down`, then `sudo tailscale serve --https=443 off`
(Tailscale mode) or close ports 80/443 again (public mode), then delete the directory. Also end the bridge's session in Instagram (see below).

---

## Disclaimer & risks

**This project is provided "AS IS", without warranty of any kind (see [LICENSE](LICENSE)). The
authors and contributors are not responsible for anything that happens to your accounts, data,
devices, servers or anyone else as a result of using it. You alone are responsible for how
you use it. Do your own research and understand what you are running before you run it. Use at
your own risk.**

This is an independent hobby project. It is **not affiliated with, endorsed by, or supported
by** Meta, Instagram, Beeper, the Matrix.org Foundation, Element, mautrix or Tailscale. All
trademarks belong to their owners.

### Account risk (Instagram / Meta)

- The bridge is an **unofficial client**. Using it **violates Meta's Terms of Use**.
- Logins come from your server's IP. Datacenter and cloud IPs in particular **look suspicious** to Meta.
- What can happen, roughly from most to least likely:
  - "Was this you?" checkpoints, verification codes, forced password resets
  - Temporary locks or messaging restrictions
  - **Permanent suspension or deletion of the account, with no appeal.** Rare, but possible at any time.
- **Don't use an account you can't afford to lose.** That includes business, creator or
  sole-access accounts.

### Privacy & security

- Your **Instagram session cookies** live in the bridge database on your server. **Anyone with
  access to that server, its disks or its backups can take over your Instagram account.**
- Messages are **decrypted on the server** as they pass between Instagram and Matrix. The
  Matrix side can be end-to-end encrypted, but the bridge necessarily sees plaintext. You are
  the operator, so you are responsible for keeping that machine secure.
- Your contacts' messages, names and photos get copied onto your server. They didn't agree to
  that. Treat their data with care and follow the privacy laws that apply to you (e.g. GDPR).

### What NOT to do

- **Don't** paste your cURL command, cookies, `sessionid`, `admin-password`, `.env` or any
  `*.yaml` from the install dir anywhere except the bridge bot: no issues, chats, screenshots, AI tools or git commits.
- **Don't** commit your install directory to git. Keep it separate from this repo.
- **Don't** open ports 8008, 8448, 29330 or 5432, ever. In public mode only 80/443 go through Caddy.
- **Don't** turn on open registration (`enable_registration`). In public mode, strangers would
  sign up within hours.
- **Don't** use public mode with a weak or reused Matrix password, or ignore updates. It's
  internet-facing.
- **Don't** use `tailscale funnel`. Funnel makes the server public. Use `serve` only.
- **Don't** spam, mass-DM, scrape, or automate messages through the bridge. That's the
  fastest way to a ban, and it may break the law.
- **Don't** bridge someone else's account, or run this for other people, without their informed consent.
- **Don't** share the server's SSH keys or leave password SSH login enabled.
- **Don't** let the bridge image get stale for months, or ignore OS security updates.

### What happens if you get it wrong

| Mistake | Possible consequence |
|---|---|
| Leaked cookies / cURL command (wrong chat, AI tool, issue, screenshot, clipboard) | Someone else is **logged into your Instagram, skipping 2FA**: reads your DMs, posts, locks you out. See [Pasting the cURL safely](#pasting-the-curl--cookies-safely) |
| Leaked `admin-password` or `.env` | Full access to your bridged messages and database |
| Wrong ports opened / open registration / weak password in public mode | Strangers create accounts, abuse your server, attack it; your IP gets flagged |
| Server compromised | All bridged messages and your Instagram session stolen |
| Spamming or automating via the bridge | Fast account restriction or permanent ban |
| No backups | Chat history and server signing keys gone for good |
| Outdated bridge | Bridge stops working; odd client behaviour may draw Meta's attention |

### If something goes wrong

1. **Cut the bridge off:** Instagram → Settings → Accounts Center → Password and security →
   **Where you're logged in** → end the bridge's session. Then change your Instagram password.
2. Stop the stack: `cd ~/matrix && sudo docker compose down`.
3. If you think the server was compromised, rotate everything (Instagram password, Matrix
   password, SSH keys) and rebuild the server from scratch.

## Credits

[mautrix](https://github.com/mautrix) by Tulir Asokan · [Synapse](https://github.com/element-hq/synapse) by Element ·
[Tailscale](https://tailscale.com). This repo only wires them together.
