# ntfy - Home Assistant Add-on

Self-hosted push notification server ([ntfy.sh](https://ntfy.sh)) with Home Assistant ingress support and optional HTTPS via the HA Let's Encrypt add-on.

## Features

- **Home Assistant Ingress**: Access the ntfy web UI directly from the Home Assistant sidebar
- **SSL support**: Use certificates issued by the [Home Assistant Let's Encrypt add-on](https://github.com/home-assistant/addons/tree/master/letsencrypt)
- **Persistent storage**: Message cache, user database, and attachments survive restarts
- **iOS push support**: Upstream relay to ntfy.sh for instant iOS notifications

## Installation

1. Add this repository to your Home Assistant add-on store
2. Install the **ntfy** add-on
3. Configure the add-on options (see below)
4. Start the add-on

## Configuration

### Minimal (ingress only, no external access)

No configuration needed. Start the add-on and access ntfy through the Home Assistant sidebar.

### With SSL (recommended for external access)

SSL certificates are managed by the [Home Assistant Let's Encrypt add-on](https://github.com/home-assistant/addons/tree/master/letsencrypt). The LE add-on issues the certificate and copies it to the shared `/ssl/` directory that ntfy reads from. Both add-ons must be configured with matching filenames.

**Step 1** — Configure the HA Let's Encrypt add-on to issue a cert for your ntfy domain and copy it to `/ssl/` with a unique filename:

```yaml
# HA Let's Encrypt add-on configuration
domains:
  - ntfy.example.com
certfile: ntfy.pem
keyfile: ntfy.key
```

**Step 2** — Configure ntfy to use those same filenames:

```yaml
# ntfy add-on configuration
domain: "ntfy.example.com"
ssl: true
certfile: "ntfy.pem"
keyfile: "ntfy.key"
auth_default_access: "deny-all"
```

**Step 3** — Run the HA Let's Encrypt add-on to issue/renew the certificate, then start ntfy.

Ensure port 443 is forwarded from your router to your Home Assistant host for external HTTPS access. The LE add-on handles renewal automatically; restart ntfy after each renewal to pick up the new certificate.

## Options

| Option | Default | Description |
|--------|---------|-------------|
| `domain` | `""` | Public domain name for external access |
| `ssl` | `false` | Enable HTTPS using certificates from `/ssl/` |
| `certfile` | `fullchain.pem` | SSL certificate filename (relative to `/ssl/`) |
| `keyfile` | `privkey.pem` | SSL private key filename (relative to `/ssl/`) |
| `auth_default_access` | `read-write` | Default access: `read-write`, `read-only`, `write-only`, `deny-all` |
| `upstream_base_url` | `https://ntfy.sh` | Upstream server for iOS push notifications |
| `log_level` | `info` | Log verbosity: `trace`, `debug`, `info`, `warn`, `error` |
| `extra_config_path` | `""` | Extra `server.yml` settings to merge in, relative to `/config` |

### Extra git-managed config file

Set `extra_config_path` to a YAML file, **relative to `/config`** (your HA
config directory), for example `ntfy/extra.yml`. A leading `/config/` is also
accepted.

```
/config/ntfy/
    extra.yml        # e.g. visitor-request-limit-burst, enable-signup, ...
```

ntfy's `server.yml` has no native include, so the add-on appends this file's
contents after its own generated settings. It must not set a key the add-on
already manages (`base-url`, `listen-http`, `listen-https`, `cert-file`,
`key-file`, `behind-proxy`, `cache-file`, `cache-duration`, `auth-file`,
`attachment-cache-dir`, `auth-default-access`, `upstream-base-url`,
`log-level`, `log-format`, `keepalive-interval`) — the add-on refuses to
start and names the conflicting key if it does. Use it for any other
[ntfy server option](https://docs.ntfy.sh/config/) the add-on doesn't expose.

## Ports

| Port | Purpose |
|------|---------|
| 443 | ntfy HTTPS API (optional, requires `ssl: true`) |

## Usage

### Send a notification

```bash
curl -d "Hello from Home Assistant" https://ntfy.example.com/my-topic
```

### Subscribe in the ntfy app

Point the ntfy Android/iOS app at `https://ntfy.example.com` and subscribe to your topics.

### Home Assistant automations

Use the [REST command](https://www.home-assistant.io/integrations/rest_command/) integration:

```yaml
rest_command:
  ntfy_notify:
    url: "https://ntfy.example.com/my-topic"
    method: POST
    content_type: "application/json"
    payload: '{"message": "{{ message }}", "title": "{{ title }}"}'
```

## More information

- [ntfy documentation](https://docs.ntfy.sh/)
- [ntfy GitHub](https://github.com/binwiederhier/ntfy)
- [Home Assistant Let's Encrypt add-on](https://github.com/home-assistant/addons/tree/master/letsencrypt)
