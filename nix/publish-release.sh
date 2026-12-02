# Publishes one release of djpi on the forge: the release `v<version>` at the
# commit nixbot built and tested. No assets and no notes: a consumer takes the
# repository as a flake input, and the commits are the notes.
#
# Running it again for the same version changes nothing: a release that
# exists is kept.
#
# Usage: publish-release REPOSITORY_API_URL COMMIT VERSION
# The forge's token is read from the environment variable FORGE_TOKEN.

repository_api_url=$1
commit=$2
version=$3
: "${FORGE_TOKEN:?the token of the forge}"

# `0.<commit count>`: two parts. The older `v0.x.y` tags have three.
if [[ ! $version =~ ^0\.[0-9]+$ ]]; then
  echo "not a release version: $version" >&2
  exit 1
fi
if [[ ! $commit =~ ^[0-9a-f]{40}$ ]]; then
  echo "not a commit: $commit" >&2
  exit 1
fi
tag="v$version"

# The request that creates the release of TAG at COMMIT.
describe_release() {
  jq --null-input --arg tag "$1" --arg commit "$2" \
    '{tag_name: $tag, target_commitish: $commit, name: $tag, body: ""}'
}

temporary_directory=$(mktemp --directory)
trap 'rm -rf "$temporary_directory"' EXIT
(
  umask 077
  printf 'Authorization: token %s\n' "$FORGE_TOKEN" > "$temporary_directory/headers"
)

status=$(curl --silent --show-error --header @"$temporary_directory/headers" \
  --output /dev/null --write-out '%{http_code}' \
  --url "$repository_api_url/releases/tags/$tag")
case $status in
  200) echo "$tag exists" ;;
  404)
    describe_release "$tag" "$commit" \
      | curl --fail --silent --show-error --request POST --header @"$temporary_directory/headers" \
        --header "Content-Type: application/json" --data @- \
        --output /dev/null --url "$repository_api_url/releases"
    echo "made the release $tag at $commit"
    ;;
  *)
    echo "the forge answered $status for the release $tag" >&2
    exit 1
    ;;
esac
