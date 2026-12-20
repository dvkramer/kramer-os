#!/usr/bin/env bash
# ONE-TIME repository owner setup. Run as your normal user on Linux.
# Requires an authenticated GitHub CLI with admin access to both repositories.
# Never commit or print the private signing key.
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Run as your normal user, not root." >&2; exit 1; }
for cmd in gh gpg jq base64; do
  command -v "$cmd" >/dev/null || { echo "Missing $cmd (sudo apt install gh gnupg jq)" >&2; exit 1; }
done
dak_repo=dvkramer/DAK
os_repo=dvkramer/kramer-os
os_branch=dak-integration
gh auth status
for repo in "$dak_repo" "$os_repo"; do
  [[ $(gh repo view "$repo" --json viewerPermission --jq '.viewerPermission') == ADMIN ]] ||
    { echo "Admin access required: $repo" >&2; exit 1; }
done

# Keep this dedicated archive key in an isolated, private keyring. The CI copy
# has no passphrase so that it can sign unattended. Back up the directory
# securely offline (including its revocation certificate); never put it in git.
export GNUPGHOME="$HOME/.local/share/dak-archive-signing/gnupg"
mkdir -p "$GNUPGHOME"; chmod 700 "$GNUPGHOME"
if ! gpg --batch --with-colons --list-secret-keys | grep -q '^sec:'; then
  gpg --batch --pinentry-mode loopback --passphrase '' \
    --quick-generate-key 'DAK Archive Signing <26096660+dvkramer@users.noreply.github.com>' rsa3072 sign 0
fi
fingerprint=$(gpg --batch --with-colons --fingerprint --list-secret-keys |
  awk -F: '$1=="sec"{n++} $1=="fpr"&&!seen{print $10;seen=1} END{if(n!=1)exit 1}')
[[ $fingerprint =~ ^[A-F0-9]{40}$ ]]
previous=$(gh variable list --repo "$dak_repo" --json name,value --jq '.[] | select(.name=="DAK_APT_FINGERPRINT") | .value')
[[ -z $previous || $previous == "$fingerprint" ]] || {
  echo "DAK already uses a different signing key; refusing accidental rotation." >&2; exit 1;
}
if [[ -z $previous ]]; then
  [[ -z $(gh secret list --repo "$dak_repo" --json name --jq '.[] | select(.name=="DAK_APT_SIGNING_KEY") | .name') ]] ||
    { echo "Existing signing secret lacks its fingerprint; resolve manually." >&2; exit 1; }
fi

# Provision only the PUBLIC key into the OS PR; refusal to overwrite a
# different key protects existing installations from accidental trust changes.
put_public_file() {
  local path="$1" payload="$2" current
  if current=$(gh api "repos/$os_repo/contents/$path?ref=$os_branch" --jq .content 2>/dev/null); then
    [[ $(tr -d '[:space:]' <<< "$current") == "$payload" ]] || {
      echo "Refusing to replace existing public trust anchor: $path" >&2; exit 1;
    }
    return
  fi
  jq -n --arg branch "$os_branch" --arg content "$payload" \
    --arg message "chore(dak): pin public archive trust anchor ($path)" \
    '{branch:$branch,message:$message,content:$content}' |
    gh api --method PUT "repos/$os_repo/contents/$path" --input - --jq .commit.sha
}
put_public_file config/dak-archive-keyring.asc "$(gpg --batch --armor --export "$fingerprint" | base64 -w0)"
put_public_file config/dak-archive-fingerprint "$(printf '%s\n' "$fingerprint" | base64 -w0)"

# Create Pages only if absent. Do not take over an existing legacy site.
if pages=$(gh api "repos/$dak_repo/pages" 2>/dev/null); then
  [[ $(jq -r .build_type <<< "$pages") == workflow ]] || {
    echo "Existing Pages site uses another deployment mode; inspect Settings > Pages." >&2; exit 1;
  }
else
  gh api --method POST "repos/$dak_repo/pages" -f build_type=workflow --jq .html_url
fi

# The private key goes straight from GnuPG to GitHub's encrypted secret store.
# It is never written to a repository, environment variable or log.
gh variable set DAK_APT_FINGERPRINT --repo "$dak_repo" --body "$fingerprint"
gpg --batch --armor --export-secret-keys "$fingerprint" |
  gh secret set DAK_APT_SIGNING_KEY --repo "$dak_repo"
gh variable set DAK_APT_ENABLED --repo "$dak_repo" --body true

echo "DAK signing and Pages configured. Public fingerprint: $fingerprint"
echo "Public trust anchor staged on $os_repo:$os_branch."
echo "After the tested DAK pipeline reaches dev, run the DAK upstream release workflow once."
echo "Do not merge the OS integration until https://dvkramer.github.io/DAK/apt/InRelease is live and verified."
echo "Securely back up $GNUPGHOME; it contains a private archive signing key."
