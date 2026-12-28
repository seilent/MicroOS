# NetworkManager patches

The RPM is Fedora's `NetworkManager-1.56.1-3.fc44` source package with its five patches and three more.
`NetworkManager.spec` is Fedora's with these changes: Release gets `.microos`, Vendor MicroOS, no debuginfo, no test
programs, the three patches. `build.sh` makes the same changes to the spec in the source package and stops if the
result differs.

| Patch | Upstream | Author |
|---|---|---|
| `0101-device-add-private-getter-for-property-auth-retries.patch` | `a3267aaf7bfa`, in 1.58 | Jan Fooken |
| `0102-device-add-public-method-nm_device_auth_retries_has_next.patch` | `6dc51ddf01af`, in 1.58 | Jan Fooken |
| `0103-wifi-use-authentication-retry-mechanism.patch` | `746a5902ad85`, in 1.58 | Jan Fooken |

1.56 takes a WPA handshake that times out for a wrong password. With no agent to ask for a new one, the connection fails
with `no-secrets` and does not connect by itself again until the next sleep or restart. One lost handshake after a wake
leaves the device without Wi-Fi. With `0103` a network that has connected before is tried again with its saved password.
`connection.auth-retries` counts the password lookup at the start of the connection too, so 5 in `10-microos.conf` gives
four handshakes, about 40 s.

Goes once Fedora 44 ships 1.58 or carries the three patches.
