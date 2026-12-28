# Reaching Nubilo from anywhere

Phones and laptops away from home need a public HTTPS address with a certificate Apple trusts (iOS Calendar and Contacts use plain CalDAV/CardDAV and cannot use an in-app tunnel). `nubilo setup` offers five ways:

| Mode | What runs where | Router changes |
| --- | --- | --- |
| **relay** (recommended) | Home server joins a [wired](https://github.com/lum1n/wired) overlay; a small VPS runs `nubilo relay`, which forwards public TCP 443/80 into it | none |
| **proxy** | Like relay, but the relay runs behind a TLS-terminating proxy such as [exe.dev](https://exe.dev) (one HTTPS name, no public ports). The proxy holds the certificate and **can read the traffic** | none |
| **direct** | The server itself listens on :443/:80 (a VPS, or a port forward at home) | forward 443 and 80 |
| **tailscale** | Devices on your tailnet use the server's MagicDNS name with a certificate from `tailscale cert`; TLS ends at home | none |
| **lan** | Home network only, self-signed certificate | none |

In relay and direct mode the home server obtains a Let's Encrypt certificate for your domain by itself (TLS-ALPN-01 on 443, HTTP-01 on 80 as fallback) and terminates TLS. The VPS only moves encrypted bytes: it holds no keys and no data, and can at worst stop traffic. See SECURITY.md §15a.

## Relay setup

You need a domain name you control and a Linux VPS with a public IP (the smallest size is plenty).

1. **Build** a binary with wired support (needs Go and a C compiler; it downloads wired's library from its release):

   ```sh
   scripts/build-wired.sh bin/nubilo linux/amd64
   ```

   `nubilo version` prints `wired: yes`. Default `go build` produces binaries without wired (`wired: no`) that can run in lan or direct mode.

2. **VPS:** copy the binary and run

   ```sh
   scripts/install-relay.sh --public-host relay.example.com --binary ./nubilo
   ```

   or by hand:

   ```sh
   nubilo relay init --public-host 203.0.113.7   # prints the relay invite (a secret) and a QR code
   nubilo relay install                         # systemd user service; or `nubilo relay run`
   ```

   Open TCP 80, 443, 7443 and UDP 7443, 7842. On Linux, low ports for a user service need `sysctl net.ipv4.ip_unprivileged_port_start=80` and `loginctl enable-linger $USER` (the script does both).

3. **DNS:** point an A (and AAAA) record for your domain, e.g. `cloud.example.com`, at the VPS.

4. **Home server:**

   ```sh
   nubilo setup                      # choose relay, enter the domain and paste the invite
   # or non-interactively:
   nubilo setup --yes --mode relay --domain cloud.example.com --email you@example.com --relay-invite 'wired1…'
   ```

   Setup joins the overlay, installs the service, waits until `https://cloud.example.com/api/v1/status` answers, and prints an admin invite QR code for the Nubilo app.

5. **Check:** `nubilo doctor` shows `DNS`, `relay — connected (direct path)` (or `relay path` when the peers cannot reach each other directly), `https://cloud.example.com` and `public certificate`.

Relay housekeeping on the VPS:

```sh
nubilo relay members             # nodes and how traffic flows to them
nubilo relay invite --rotate     # new invite; existing members stay joined
nubilo relay revoke NAME         # remove a node (also rotates the invite)
```

## Behind a TLS-terminating proxy (exe.dev)

Hosts like exe.dev give a VM one HTTPS name (`<vm>.exe.xyz`) whose proxy terminates TLS and forwards plain HTTP to one port; there are no public ports for the VPS relay. `nubilo relay --behind-proxy` runs there instead: on that one port it serves wired's relay (`/relay`, `/ping`) and forwards every other request over the overlay to the home server's plain-HTTP `web` service.

**Trade-off.** The proxy holds the certificate and sees every request in plaintext: calendars, contacts, files, photos and app passwords. wired encrypts only the hop from the VM to your home. Use the VPS relay above when TLS must end at home. See SECURITY.md §15c.

1. **VM** (exe.dev forwards to port 8000 by default):

   ```sh
   ssh exe.dev new --name=nubilo
   scp bin/nubilo nubilo.exe.xyz:~/.local/bin/nubilo      # built with scripts/build-wired.sh
   ssh nubilo.exe.xyz
   nubilo relay init --behind-proxy https://nubilo.exe.xyz   # prints the relay invite (a secret)
   XDG_RUNTIME_DIR=/run/user/$(id -u) nubilo relay install
   ```

   Then make it public: `ssh exe.dev share set-public nubilo` (and `ssh exe.dev share port nubilo 8000` if the VM forwards elsewhere). A custom domain works too: a CNAME to `nubilo.exe.xyz`, `ssh exe.dev domain add nubilo cloud.example.com`, and `--behind-proxy https://cloud.example.com`.

2. **Home server:**

   ```sh
   nubilo setup --mode proxy --domain nubilo.exe.xyz --relay-invite 'wired1…'
   ```

   No ACME runs at home in this mode. The relay passes the client address (the last `X-Forwarded-For` entry the proxy added) in its own header, which the home server trusts on the overlay listener only.

3. **Check:** `curl -s -o /dev/null -w '%{http_code}' https://nubilo.exe.xyz/api/v1/status` prints `401`, and `nubilo doctor` shows `relay — connected` plus a `TLS termination` warning that names the proxy. Paired apps switch to the public address on their own (they read `public_url` from `/api/v1/me`). Install the Calendar & Contacts profile again from the app so the accounts use it.

Without inbound UDP on the VM, traffic flows on wired's relay path (through the proxy's WebSocket) rather than a direct path; that is expected.

## Upgrading wired

The relay and the home server must link the same wired protocol version: a node on another version can join as a member but gets no path (`nubilo relay members` shows `path=none`, and the relay logs `dial web@home: timed out`). `scripts/build-wired.sh` links the wired release in `go.mod`, and `nubilo version` prints its commit (such as `wired: ca45dfbf1544`); compare it on both machines.

A home server and relay that both have the updater (`nubilo update`) do this on their own: the home server tells the relay to update first, over the overlay, then updates itself; a relay whose home server doesn't reconnect within 10 minutes rolls back. By hand (a relay from before the updater, or updates turned off), upgrade both together, relay first:

1. Back up the wired state on both: `~/.nubilo-relay/wired` on the relay, `~/.nubilo/wired` at home. The first start on the new version rewrites it in a format the old version cannot read.
2. Stop the relay, install the new binary, start it.
3. Install the new binary at home and restart. A home server that started while the relay was on the old version also retries on its own (5 s, backing off to 5 min) and joins once the relay is upgraded.
4. `nubilo relay members` on the relay shows `home` with `path=direct` or `path=relay`.

Rolling back means the old binaries and the backed-up wired state on both.

## Tailscale

Every device that should reach the server joins your tailnet (the Tailscale app on the iPhone and the Mac). The server keeps listening on its LAN port; Tailscale mode only changes the name and certificate devices use.

1. In the Tailscale admin console, under **DNS**, turn on MagicDNS and **HTTPS Certificates**.
2. If the server runs as a normal user, let it ask tailscaled for certificates once: `sudo tailscale set --operator=$USER`.
3. Home server:

   ```sh
   nubilo setup --mode tailscale
   ```

   Setup reads the node's name (e.g. `box.tail1234.ts.net`) from `tailscale status`, fetches its certificate into `<data-dir>/tailscale/`, and makes `https://box.tail1234.ts.net:8443` the device URL. The server serves that certificate when a client asks for the name, asks tailscaled again every day (tailscaled renews it before it expires), and serves its self-signed certificate to every other name and while no certificate is available.

4. **Check:** `nubilo doctor` shows `tailscale — box.tail1234.ts.net` and the MagicDNS URL answering with a trusted certificate. Paired apps move to the URL by themselves once it answers for them; install the Calendar & Contacts profile again from the app so the accounts use it.

The certificate comes from Let's Encrypt, so the name appears in public Certificate Transparency logs. Nothing else about the tailnet is published.

### Tailscale Funnel (optional)

[Funnel](https://tailscale.com/kb/1223/funnel) can open the same name to the internet without a VPS. Forward raw TCP so TLS still ends at home, with the certificate above:

```sh
tailscale funnel --bg --tcp 443 tcp://127.0.0.1:8443
```

Then set `"port": 443` under `public.tailscale` in `config.json` and restart the server, so device URLs drop the `:8443`. Funnel forwards from tailscaled on the same host, so the server sees every public client as `127.0.0.1`: per-IP rate limits then apply to all of them together. Nubilo does not set Funnel up for you.

To keep the public clients' addresses, give Funnel a listener of its own that reads the PROXY protocol header tailscaled can send. Add `"funnel_listen": "127.0.0.1:8444"` under `public.tailscale` (it must be a loopback address and differ from `listen`), restart the server, and point Funnel at it instead:

```sh
tailscale funnel --bg --tcp 443 --proxy-protocol 1 tcp://127.0.0.1:8444
```

That listener serves the same API and certificates as the LAN one, but drops every connection that does not start with a PROXY v1 header naming the client, so it only works through Funnel. Keep the LAN listener for tailnet and local clients.

## Direct setup

```sh
nubilo setup --yes --mode direct --domain cloud.example.com --email you@example.com
```

The server listens on `public.direct_listen` (`:443`) and `:80` in addition to the LAN listener. Forward both ports on your router if the host is behind NAT.

## Smoke test (do this on Let's Encrypt staging first)

Staging avoids the production rate limits while you test DNS and the relay path.

1. VPS: `nubilo relay init --public-host <ip> && nubilo relay run`.
2. Home: `nubilo setup --mode relay --domain <domain> --relay-invite '<invite>' --acme-staging`.
3. From a phone on mobile data (not Wi-Fi): `curl -vk https://<domain>/api/v1/status` returns **401**; the certificate is issued by "(STAGING) …".
4. `nubilo doctor` is green apart from the expected staging warning on `public certificate`.
5. Stop the relay (`systemctl --user stop nubilo-relay`): `nubilo doctor` reports `relay: unreachable`, while the LAN URL (`https://<lan-ip>:8443`) still answers.
6. Switch to production: delete `public.acme.directory` from `config.json` (or rerun setup without `--acme-staging`), remove `<data-dir>/acme`, restart the server, and repeat step 3 without `-k`.

Verified locally (loopback ports instead of 443/80, no ACME): HTTPS through the relay reaches the home server, `:80` redirects to HTTPS, public responses carry HSTS, `relay members` shows the home node on a direct path, and stopping the relay makes doctor report `relay: unreachable` while the LAN listener keeps working. TLS-ALPN-01 through the relay has **not** yet been verified against Let's Encrypt; HTTP-01 on the forwarded :80 is the fallback.

## Limits

- The relay passes the client address to the home server in a PROXY v1 header, so per-IP rate limits and logs see real clients (trusted only on the overlay listener; see SECURITY.md §15).
- Builds with wired are only produced for targets wired has a release library for: linux amd64/arm64 and darwin arm64. `WIRED_SRC=<checkout> scripts/build-wired.sh` compiles it for others, with Rust.
