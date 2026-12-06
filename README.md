# tools

## plaidexpenses.py

A Mint-style personal expense tracker built on the [Plaid API](https://plaid.com/docs/).
Link bank/card accounts once via [Plaid Hosted Link](https://plaid.com/docs/link/hosted-link/)
in the browser, then sync transactions incrementally and get monthly
spending-vs-budget reports in the terminal. Python 3.9+ standard library
only — no pip installs. Hosted Link means OAuth institutions (Chase,
Schwab, Fidelity, Capital One, BofA, Wells Fargo, Citi, …) work without
registering redirect URIs or running any web server.

### Setup

1. Create a (free) account at [dashboard.plaid.com](https://dashboard.plaid.com)
   and grab your client id and sandbox secret from **Developers → Keys**.
   Sandbox uses fake institutions (user `user_good`, password `pass_good`)
   so you can try the whole flow immediately. To connect real accounts,
   apply for production access from the same dashboard (free tier available
   for personal use; approval usually takes a few days).
2. Export credentials — the secret can be a 1Password secret reference,
   which is resolved via `op read` at runtime so it never sits in your
   shell profile in plaintext:

   ```sh
   export PLAID_CLIENT_ID=xxxx
   export PLAID_SECRET="op://Private/Plaid/sandbox-secret"
   export PLAID_ENV=sandbox   # or production
   ```

### Usage

```
./plaidexpenses.py check BANK...     # Plaid coverage / OAuth status lookup
./plaidexpenses.py link              # connect an account (opens browser)
./plaidexpenses.py accounts          # balances per linked account
./plaidexpenses.py sync              # pull new/changed transactions
./plaidexpenses.py report            # this month's spend vs. budgets
./plaidexpenses.py report --month 2026-06
./plaidexpenses.py csv > all.csv     # export the full transaction store
```

Coverage check for the target institution list:

```sh
./plaidexpenses.py check schwab fidelity chase "wells fargo" citibank \
  "oneaz" "hsa bank" "caltech employees" "capital one" comenity \
  "bank of america"
```

Run `link` once per institution; each linked item syncs independently.

### Crypto

Plaid doesn't cover exchanges or wallets, so `crypto` handles those
directly:

```
./plaidexpenses.py crypto            # portfolio snapshot with USD values
./plaidexpenses.py history           # on-chain tx history per wallet
./plaidexpenses.py history --limit 50
```

The first run writes `~/.local/share/plaid-expenses/crypto.json`. Two
kinds of sources go in it:

- **Coinbase** — create a **read-only** ES256 API key at
  [portal.cdp.coinbase.com](https://portal.cdp.coinbase.com) (View
  permission only; never grant Trade/Transfer for this). Set
  `coinbase_key` to the downloaded key-JSON's path, or to an `op://`
  1Password reference holding its contents. Requests are signed with
  ES256 JWTs via `openssl` — no pip packages needed.
- **Self-custody wallets** — watch-only: list public addresses with
  `"chain": "btc"` or `"chain": "eth"`. Balances come from public data
  (mempool.space / an Ethereum RPC), transaction history from
  mempool.space and Blockscout, spot prices from Coinbase's public price
  API. Only native BTC/ETH activity is tracked, not ERC-20 tokens.

Watch-only caveats: everything at an address is public (that's what makes
this work keylessly), but modern BTC wallets rotate addresses — a single
address shows only part of a wallet's activity unless you reuse
addresses; full-wallet tracking needs xpub support (not implemented).
Querying these public APIs also tells those services which addresses your
IP is interested in — run your own node/indexer if that association
matters to you.

`sync` also ingests crypto activity into the shared transaction store, so
`report` and `csv` include it: Coinbase transactions arrive as
`CRYPTO_EXCHANGE` (USD value at execution time, straight from the API)
and on-chain transfers as `CRYPTO_ONCHAIN` (valued at that date's spot
price via Coinbase's historical price API). Re-syncing is idempotent —
deterministic keys mean updates overwrite rather than duplicate.

Interpretation caveats for the report:

- **Self-transfers appear on both sides.** A Coinbase→Ledger withdrawal
  is a `CRYPTO_EXCHANGE` debit *and* a `CRYPTO_ONCHAIN` credit; they
  roughly net out but inflate both gross totals.
- **A Coinbase buy funded from a bank account also shows up twice** —
  once from Plaid (the bank debit) and once as `CRYPTO_EXCHANGE`. Watch
  for that when reading `net`.
- On-chain sync covers the most recent ~50 transactions per address per
  run; sync regularly to keep continuous history.

**Never put private keys or seed phrases in any config for any tool.**
Watch-only addresses and a View-scoped API key are all this needs, and
all it should ever have.

The first `report` run writes a budget template to
`~/.local/share/plaid-expenses/budgets.json`; edit it with monthly limits
keyed by Plaid category name (categories appearing in your data are shown
in the report, so run it once to see what to budget).

### Security notes

- **Your bank credentials never touch this script.** Linking happens
  entirely on Plaid's hosted page (OAuth banks redirect to the bank's own
  login); the script only ever receives an access token, stored
  `chmod 600` in `~/.local/share/plaid-expenses/items.json`.
- That token grants read access to your transactions — treat the data
  directory like a password. It lives outside the repo by design.

## startopenvpn.sh

Connect to an OpenVPN server that requires username/password plus a TOTP
2FA code (delivered via OpenVPN's `static-challenge` mechanism), fetching
the TOTP automatically from 1Password so you never have to type a code.

### How it works

When a VPN profile contains a `static-challenge` directive, the OpenVPN
client normally stops and prompts you for the authenticator code, then
combines it with your password into a single string:

```
SCRV1:base64(password):base64(otp)
```

and sends that as the password. This script builds that string itself —
password from a local credentials file, OTP from the 1Password CLI — and
runs openvpn against a temporary copy of the profile with the
`static-challenge` line removed, so the whole connection is prompt-free
(aside from 1Password's unlock/biometric approval).

Temporary files holding credentials are created with owner-only
permissions and deleted when openvpn exits.

### Prerequisites

- OpenVPN 2.x client (MacPorts' `openvpn2` or Homebrew's `openvpn`)
- [1Password CLI](https://developer.1password.com/docs/cli/) (`op`) and
  the 1Password desktop app, with CLI integration turned on (Setup step 2)
- A 1Password item containing the TOTP secret for your VPN account
- Your `.ovpn` profile, with `static-challenge` in the default `scrv1`
  format (if your server uses `concat` format, adapt the `printf` in
  `connect()` to `password+otp` concatenation instead)

### Setup

1. Create a credentials file (default `~/.openvpnauth.txt`) with your VPN
   username on line 1 and password on line 2 — the password only, not the
   OTP. This zsh snippet keeps the password off the screen and out of
   shell history:

   ```
   umask 077
   read -r "u?VPN username: "
   read -rs "p?VPN password: "; echo
   printf '%s\n%s\n' "$u" "$p" > ~/.openvpnauth.txt
   unset u p
   chmod 600 ~/.openvpnauth.txt
   ```

   Put the `.ovpn` profile outside the repo too (default
   `~/.config/profile-userlocked.ovpn`) and `chmod 600` it.

2. Connect the 1Password CLI to the desktop app:

   - In 1Password, **Settings → Developer → Integrate with 1Password
     CLI**. Turning on **Settings → Security → Touch ID** makes the daily
     approval one tap.
   - Don't use `op account add` / `eval $(op signin)`. A manually added
     account makes `op` expect its own session token and skip the app
     ("You are not currently signed in", no prompt). If you already added
     one, `op account forget <shorthand>`.
   - macOS may block `op` from reading 1Password's app data, so it thinks
     the app isn't installed (`op account list` is empty; `op whoami
     --debug` shows `settings.json: operation not permitted`). Grant your
     terminal app **Full Disk Access** in System Settings → Privacy &
     Security, then restart the terminal.
   - Check it: `op item get --otp lsstovpn` should pop up a 1Password
     approval and print a code.

3. Edit the configuration block at the top of the script, or override via
   environment variables:

   | Variable       | Meaning                              | Default                              |
   |----------------|--------------------------------------|--------------------------------------|
   | `OP_BIN`       | path to the 1Password CLI            | `op` on `PATH`                       |
   | `OPENVPN_BIN`  | path to the openvpn binary           | `openvpn2`, then `openvpn` on `PATH` |
   | `VPN_PROFILE`  | path to your `.ovpn` profile         | `~/.config/profile-userlocked.ovpn`  |
   | `VPN_AUTHFILE` | path to the username/password file   | `~/.openvpnauth.txt`                 |
   | `OP_ITEM`      | 1Password item name holding the TOTP | `lsstovpn`                           |

4. (Optional, needed for `--loop` and launchd) Let openvpn start without
   a sudo password prompt by adding a narrowly-scoped sudoers rule via
   `sudo visudo`, using the path `command -v openvpn2 || command -v
   openvpn` prints:

   ```
   yourusername ALL=(root) NOPASSWD: /opt/local/sbin/openvpn2      # MacPorts
   yourusername ALL=(root) NOPASSWD: /opt/homebrew/sbin/openvpn    # Homebrew
   ```

   Caveat for Homebrew: `/opt/homebrew` is owned by your user, so anything
   running as you could replace that binary and run it as root without a
   password. MacPorts' `/opt/local` is root-owned and doesn't have this
   problem; alternatively copy the binary somewhere root-owned and point
   the rule and `OPENVPN_BIN` there.

### Usage

```
./startopenvpn.sh          # connect once; exits when the tunnel closes
./startopenvpn.sh --loop   # reconnect automatically whenever it closes
```

Loop mode is for servers that force a disconnect every 24 hours: when the
tunnel drops, the script fetches a fresh OTP and reconnects (you'll get a
1Password approval prompt once per cycle). Three rapid failures in a row
abort the loop rather than hammering the server. Stop it with Ctrl-C.

### Run automatically at login (launchd)

`local.startopenvpn.plist` is a LaunchAgent that runs
`startopenvpn.sh --loop` at login and restarts it if it ever exits. It needs
the sudoers rule from Setup step 4, since there is no terminal to type a
sudo password into. Check the rule with `sudo -n <openvpn path> --version`
— it must not prompt.

The plist pins `OPENVPN_BIN` to Homebrew's `/opt/homebrew/sbin/openvpn`
and `VPN_PROFILE` to `~/.config/profile-userlocked.ovpn`; the other
variables use the script's defaults. Add them to its `EnvironmentVariables`
if yours differ (likewise `OP_ACCOUNT` if the 1Password app has several
accounts). Edit the paths in
the plist if your username or checkout location differ, then install and
start it:

```
cp local.startopenvpn.plist ~/Library/LaunchAgents/
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.startopenvpn.plist
```

Day-to-day:

```
tail -f ~/Library/Logs/startopenvpn.log                    # watch it
launchctl print gui/$(id -u)/local.startopenvpn | grep -E 'state|pid|last exit'
launchctl kickstart -k gui/$(id -u)/local.startopenvpn     # force a fresh connect
launchctl bootout gui/$(id -u)/local.startopenvpn          # stop until next login
```

To remove it for good, `bootout` and then delete the plist from
`~/Library/LaunchAgents/`. After editing the installed plist, `bootout`
and `bootstrap` again — `kickstart` doesn't reload it.

Troubleshooting:

- `Could not find service "local.startopenvpn"` — it isn't bootstrapped
  yet; run the `cp` and `launchctl bootstrap` above.
- `required binary not found` — `op` or openvpn isn't on the plist's
  `PATH`; add its directory there.
- `could not get OTP from 1Password` with `No accounts configured` or
  `not currently signed in` — see Setup step 2. If `op` works in a
  terminal but not under launchd, macOS may be blocking `op` itself from
  the app data: add the `op` binary (resolve its real path with
  `readlink -f "$(command -v op)"`) to Full Disk Access, and again after
  each upgrade, since the path changes.

How reconnects work:

- Short drops (sleep/wake, Wi-Fi changes) are handled inside openvpn: it
  re-establishes the tunnel by itself, re-authenticating with the session
  token the server issued (OpenVPN Access Server does this).
- When the server ends the session (e.g. the 24h cycle) or rejects the
  token, openvpn exits on `AUTH_FAILED`, and the loop fetches a fresh OTP
  and reconnects. That fetch triggers a 1Password approval prompt, so the
  tunnel stays down until you approve it.
- If the loop gives up (3 rapid failures), launchd restarts it no sooner
  than `ThrottleInterval` (15 min) after the previous start.
- `launchctl bootout` sends SIGTERM; the script passes it on to openvpn, so
  routes are torn down cleanly.

### Security notes

- **Never commit your `.ovpn` profile** — user-locked profiles contain
  your private key inline. The `.gitignore` here blocks `*.ovpn` as a
  guardrail.
- **Never commit the credentials file.** Keep it `chmod 600`, outside
  the repo.
- Fully unattended operation (e.g. a 1Password service-account token on
  disk) would let anyone who compromises the machine obtain both auth
  factors — the once-per-day biometric approval is the deliberate
  trade-off.

## astroseq.sh

Take a sequence of RAW exposures on a USB-tethered Canon EOS with gphoto2.
Tested with a Canon EOS R6 Mark III and libgphoto2 2.5.34.

```
astroseq.sh NFRAMES EXPTIME [OUTDIR]
```

- Mode dial on **M**: EXPTIME is a camera shutter speed (`30`, `15`, `1/2`)
  and the camera times it.
- Mode dial on **B**: EXPTIME is whole seconds (`120`) and the Mac times it,
  opening the shutter with `eosremoterelease="Press Full MF"` and closing it
  with `Release` (`Release Full` leaves the R6 Mark III's shutter open).
- Aperture, ISO, white balance and focus stay as set on the camera.
- Frames are saved as `OUTDIR/<UTC start>_<seq>.cr3` (OUTDIR defaults to
  `~/Pictures/astro/<date>`), and each frame's EXIF (start time, exposure,
  f-number, ISO, camera temperature, shutter mode) is appended to
  `OUTDIR/log.csv`.
- A failed frame is retried once. Ctrl-C in Bulb mode closes the shutter
  before exiting. `caffeinate` keeps the Mac awake during the run.

## astrofocus.sh

A focus meter for focusing a tethered Canon EOS by hand. Each reading takes
a 5x zoomed live-view frame (a 1:1-pixel 1392×928 crop on the R6 Mark III)
and prints a sharpness score; turn the focus ring for the highest score.

```
astrofocus.sh -p [-o OUTDIR]                       # save an unzoomed frame to pick a star
astrofocus.sh [-x X -y Y] [-n COUNT] [-o OUTDIR]   # meter COUNT times (default: until Ctrl-C)
```

- `-x`/`-y` center the zoom box on a full-frame pixel (of 6960×4640), such
  as a bright star; multiply pixel coordinates on the `-p` frame (960×640)
  by 7.25. Sensor and zoom-box sizes for the R6 Mark III are set at the top
  of the script.
- The score is the mean squared gradient of the green channel, computed with
  `sips`, `od` and `awk`. A reading takes about 5 s.
- Zoomed frames are kept in OUTDIR. Ctrl-C turns live view off and reports
  the best frame.
- Focus isn't motor-driven: with an EF 8-15mm on the R6 Mark III,
  `manualfocusdrive` Near steps jump most of the way to close focus and Far
  steps aren't repeatable.

### Requirements (both scripts)

- gphoto2 with libgphoto2 2.5.34 or newer for the R6 Mark III
  (`brew install gphoto2`); 2.5.27 doesn't know the camera
- exiftool, for astroseq.sh's log
- On macOS both scripts kill `ptpcamerad` and `mscamerad-xpc` before each
  gphoto2 call, because those daemons grab the camera whenever gphoto2
  releases it.
