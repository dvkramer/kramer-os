# DAK default application and updates (26LTS)

DAK is installed into the ISO from its dedicated signed APT repository. Calamares copies that installed package, APT source, public key and update configuration to disk. There is no first-boot download and no separate OpenCode installation.

The DAK release pipeline checks upstream every Sunday. Only validated DAK packages are published. Kramer OS uses its existing daily APT refresh and unattended-upgrades service; as a result, machines receive the next weekly package automatically whenever they are online. A failed upstream build keeps the last published package in place. The repository is pinned to `dak-desktop` alone and is not trusted globally.

## One-time owner provisioning (before merging this PR)

Run on an Ubuntu machine as the owner, after authenticating `gh` with administrator access to both repositories:

```sh
sudo apt install gh gnupg jq
gh auth login
bash scripts/bootstrap-dak-apt.sh
```

The script enables GitHub Pages workflow publishing, configures the dedicated encrypted signing secret and repository variables, and commits only the public archive key and fingerprint to the `dak-integration` branch. The private key remains in the explicitly identified local GnuPG home; back it up offline. It refuses an accidental signing-key rotation. Do not place the private key in any repository.

After DAK's successful release build is published to Pages, verify its signed index, then merge and build the OS. Without that firm trust anchor or a published package the ISO build stops rather than shipping without DAK.

## Verification on a freshly installed system

```sh
dak --version
dpkg-query -W dak-desktop
apt-cache policy dak-desktop
sudo unattended-upgrade --dry-run --debug
```

The candidate must come from the signed DAK repository, and the normal desktop launcher must open DAK. Keep the key and package name stable across future releases.
