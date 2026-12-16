# tempo-api

Running web server locally:

```sh
bundle install
bundle exec rackup
```

Tests

```sh
bundle exec rspec
```

Deploy (Hatchbox deploys automatically on push to master)
```sh
git push origin master
```

## Local development (Windows)

The project requires Ruby 3.3.x. On Windows, install Ruby 3.3 with RubyInstaller
and its MSYS2 development tools, then open a new PowerShell terminal in this
repository.

Check Ruby and install the locked dependencies:

```powershell
ruby --version
bundle --version
bundle install
```

Start the development server:

```powershell
bundle exec rackup --host 127.0.0.1 --port 9292
```

Open <http://localhost:9292/id> for the device configuration page, or
<http://localhost:9292/admin> for the admin page. The local admin password
defaults to `test`; override it before starting the server if needed:

```powershell
$env:PASSWORD = "local-dev-password"
bundle exec rackup --host 127.0.0.1 --port 9292
```

The development server stores its SQLite database in the ignored `data/`
directory. Tests use an in-memory database and VCR fixtures, so they do not
modify that local database or require live API access. Run the test suite with:

```powershell
bundle exec rspec
```

Stop the server with `Ctrl+C`.

## Temp'Orb config backup

Newer firmware keeps a backup of its config (contract, settings, first connection)
and syncs it with `POST /?id=<device-id>` instead of `GET /` (legacy firmware keeps
using `GET /`, unchanged). JSON body:

```json
{"config": {"mode": "tempo", "settings": {}, "updated_at": "2026-12-15T12:00:00Z", "pending": false},
 "first_seen": "2025-02-11T16:06:13Z"}
```

- `pending: true`: contract chosen in the captive portal, applied (contract only).
- Otherwise the most recent copy wins (`updated_at` vs `devices.config_updated_at`),
  so a lost server copy is restored from the device. Invalid backups are ignored.
- `first_seen` older than `created_at` restores it.

The response is the usual `{mode, time, actions}` plus `config` (the server copy,
always stored by the device) and `first_seen`. The captive portal gets the contract
list from `GET /contracts` (`note` is shown in the portal only).

## Remote firmware updates

The admin page publishes signed firmware: drop the `temporb-<version>.bin` and `.sig`
files made by `sign_firmware.py` (Temp'Orb firmware repository). A version starts on the
**beta** channel (devices of the beta list), then can be moved to **stable** (all devices).

- Signature: ECDSA P-256 / SHA-256 of the binary followed by `TEMPORB-FW:<version>`. It is
  checked here with the public keys of `config/firmware_keys/` (main and backup), and
  again by the device before installing. The private keys must never be on the server.
- Devices send their version in the `POST /` body (`"fw": "1.1.0"`). If a higher version is
  available, an `updateFirmware` action is added, at a random time between 1:00 and 4:00
  (Paris). Legacy firmware never sends `fw` and never gets this action (it would reject it).
- **Envoyer de suite** (beta versions only) offers the version immediately instead: devices
  install it at their next sync (restart the device to sync now). Moving the version to stable
  goes back to the night.
- Binaries are stored in a `firmware/` directory next to the SQLite database, so they
  survive deployments (`FIRMWARE_DIR` to override), and are served by
  `GET /firmware/<version>.bin`.
- A device never installs a version lower than or equal to its own: to cancel a bad stable
  version, remove it, then publish the fixed firmware with a higher version.
