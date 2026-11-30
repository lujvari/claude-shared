# shellcheck shell=bash
# Composed box images for --with FEATURE[,FEATURE...], sourced by run.sh
# (spec 0014).
#
# The base image (claude-code:local, or CLAUDE_DOCKER_IMAGE) holds what every
# box needs; every other tool is a feature under features/<name>/:
#   stage.Dockerfile  build stage, appended after `FROM fetch AS feat-<name>`;
#                     installs the tool where today's image has it
#   final.Dockerfile  final-stage snippet: COPY --link --from=feat-<name>, ENV,
#                     and the few system steps (apt, /usr/local/bin links)
#   requires          other features it needs, one per line or comma separated
# features/_fetch.Dockerfile is the shared `fetch` stage every build stage
# starts from. Build stages never start from the base, so a base rebuild
# reuses them from the build cache without downloading again.
#
# The composed Dockerfile is written to docker build's stdin with features/ as
# the only context: no --secret, no --build-arg, no workspace, no volume. The
# final image is a chain of stages, final-<name> per feature in resolve order,
# so a failure in any step names its feature. The chain runs as root with
# HOME=/nonexistent (an ARG, so it does not reach the image) and ends on
# USER 1000:1000 after checking nothing under /home/claude is root-owned: the
# base turns /root into a symlink to /home/claude, and root-owned content there
# would be copied into a fresh home volume.
#
# Identity: claude-code-box:<12 hex> over the composed Dockerfile (which names
# the base by id) and every file of the resolved features. A hit is used as
# is, with no build and no network. A miss builds; docker build -t tags only
# on success. The last image that built for a box is recorded in
# <config>/claude-docker/images/<box key> (host side, outside every mount);
# a failed build falls back to it.
#
# bash 3.2 compatible, like run.sh: no associative arrays, no mapfile, and
# space-separated strings instead of arrays that may be empty under set -u.

FEATURES_RESOLVED=
FEATURES_IMAGE=
FEATURES_HELD=

_feat_err() { echo "claude-docker: $*" >&2; }

_feat_sha() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -c1-64
  else shasum -a 256 | cut -c1-64
  fi
}

_feat_state_dir() {
  printf '%s' "${XDG_CONFIG_HOME:-$HOME/.config}/claude-docker/images"
}

_feat_has() { case " $1 " in *" $2 "*) return 0 ;; esac; return 1; }

# features_catalog DIR: feature names in catalog order (sorted), one line.
features_catalog() {
  local d n out=
  for d in "$1"/*/; do
    n=$(basename "$d")
    case "$n" in _*|*[!a-z0-9-]*) continue ;; esac
    out="$out $n"
  done
  printf '%s' "${out# }"
}

_feat_requires() {
  [ -f "$1/$2/requires" ] || return 0
  tr ',\n' '  ' <"$1/$2/requires"
}

# features_resolve DIR LIST: LIST is comma and/or space separated; `full` is
# the whole catalog. Sets FEATURES_RESOLVED to the names plus everything they
# require, each after its requirements, ties in catalog order. An unknown name
# returns 2 after naming it and the catalog.
features_resolve() {
  local dir=$1 catalog want n r added out left progress
  catalog=$(features_catalog "$dir")
  case "$2" in
    *[!a-z0-9,\ -]*)
      _feat_err "--with: '$2' is not a feature list. Catalog: ${catalog// /, } (or full for all)"
      return 2 ;;
  esac
  want=
  for n in $(printf '%s' "$2" | tr ',' ' '); do
    if [ "$n" = full ]; then want="$want $catalog"; continue; fi
    if ! _feat_has "$catalog" "$n"; then
      _feat_err "--with: unknown feature '$n'. Catalog: ${catalog// /, } (or full for all)"
      return 2
    fi
    _feat_has "$want" "$n" || want="$want $n"
  done
  added=1
  while [ "$added" = 1 ]; do
    added=0
    for n in $want; do
      for r in $(_feat_requires "$dir" "$n"); do
        if ! _feat_has "$catalog" "$r"; then
          _feat_err "feature '$n' requires unknown feature '$r'"
          return 2
        fi
        _feat_has "$want" "$r" || { want="$want $r"; added=1; }
      done
    done
  done
  out=
  left=1
  while [ "$left" = 1 ]; do
    left=0 progress=0
    for n in $catalog; do
      _feat_has "$want" "$n" || continue
      _feat_has "$out" "$n" && continue
      for r in $(_feat_requires "$dir" "$n"); do
        _feat_has "$out" "$r" || { left=1; continue 2; }
      done
      out="$out $n" progress=1
    done
    if [ "$left" = 1 ] && [ "$progress" = 0 ]; then
      _feat_err "feature requires form a cycle among:$want"
      return 2
    fi
  done
  FEATURES_RESOLVED="${out# }"
}

# features_from_flags AWS ADO ADO_ADMIN TFE TOFU: the features the credential
# flags imply (each argument 1 or 0), space separated.
features_from_flags() {
  local out=
  [ "$1" = 1 ] && out="$out aws"
  { [ "$2" = 1 ] || [ "$3" = 1 ]; } && out="$out azure"
  { [ "$4" = 1 ] || [ "$5" = 1 ]; } && out="$out terraform"
  printf '%s' "${out# }"
}

# _feat_recipe_hash DIR NAME: sha256 over the paths and contents of every file
# in features/NAME.
_feat_recipe_hash() {
  (
    cd "$1" || exit 1
    find "$2" -type f ! -name '*.pyc' | LC_ALL=C sort | while IFS= read -r f; do
      printf '%s\n' "$f"; _feat_sha <"$f"; echo
    done
  ) | _feat_sha
}

# features_dockerfile DIR BASE_REF BASE_ID NAMES: the composed Dockerfile.
features_dockerfile() {
  local dir=$1 base=$2 id=$3 names=$4 n prev
  printf '# claude-docker composed image (spec 0014)\n# base %s\n# features %s\n\n' "$id" "$names"
  cat "$dir/_fetch.Dockerfile"
  for n in $names; do
    [ -f "$dir/$n/stage.Dockerfile" ] || continue
    printf '\nFROM fetch AS feat-%s\n' "$n"
    cat "$dir/$n/stage.Dockerfile"
  done
  prev=$base
  for n in $names; do
    printf '\nFROM %s AS final-%s\nARG HOME=/nonexistent\nUSER root\n' "$prev" "$n"
    [ -f "$dir/$n/final.Dockerfile" ] && cat "$dir/$n/final.Dockerfile"
    prev=final-$n
  done
  printf '\nFROM %s AS final\n' "$prev"
  printf '%s\n' 'USER root' \
    'RUN if [ -n "$(find /home/claude -xdev -user 0 -print -quit)" ]; then \' \
    '      echo "root-owned files under /home/claude:" >&2; find /home/claude -xdev -user 0 >&2; exit 1; \' \
    '    fi' \
    'USER 1000:1000'
}

# _feat_tag DOCKERFILE NAMES DIR: the composed image's tag.
_feat_tag() {
  local n
  {
    cat "$1"
    for n in $2; do printf '%s=%s\n' "$n" "$(_feat_recipe_hash "$3" "$n")"; done
  } | _feat_sha | cut -c1-12 | sed 's/^/claude-code-box:/'
}

_feat_state_get() { sed -n "s/^$2=//p" "$1" 2>/dev/null | head -1; }

# _feat_changes STATE BASE_ID NAMES DIR: one line saying why the box's image
# differs from its last build, or nothing when there was none.
_feat_changes() {
  local state=$1 id=$2 names=$3 dir=$4 old changed= new= n why=
  [ -f "$state" ] || return 0
  old=$(_feat_state_get "$state" features)
  for n in $names; do
    if _feat_has "$old" "$n"; then
      [ "$(_feat_state_get "$state" "recipe.$n")" = "$(_feat_recipe_hash "$dir" "$n")" ] \
        || changed="$changed, $n"
    else
      new="$new, $n"
    fi
  done
  [ -n "$changed" ] && why="$why; recipes changed: ${changed#, }"
  [ -n "$new" ] && why="$why; features added: ${new#, }"
  [ "$(_feat_state_get "$state" base)" != "$id" ] && why="$why; base image changed"
  [ -n "$why" ] || why="; feature set or composer changed"
  printf '%s' "${why#; }"
}

# _feat_missing STATE NAMES DIR: what the last good image lacks or has stale.
_feat_missing() {
  local state=$1 names=$2 dir=$3 old n out=
  old=$(_feat_state_get "$state" features)
  for n in $names; do
    if ! _feat_has "$old" "$n"; then out="$out, $n (missing)"
    elif [ "$(_feat_state_get "$state" "recipe.$n")" != "$(_feat_recipe_hash "$dir" "$n")" ]; then
      out="$out, $n (stale)"
    fi
  done
  printf '%s' "${out#, }"
}

_feat_write_state() {
  local state=$1 tag=$2 id=$3 names=$4 dir=$5 n
  mkdir -p "$(dirname "$state")"
  {
    printf 'tag=%s\nbase=%s\nfeatures=%s\n' "$tag" "$id" "$names"
    for n in $names; do printf 'recipe.%s=%s\n' "$n" "$(_feat_recipe_hash "$dir" "$n")"; done
  } >"$state.tmp.$$" && mv "$state.tmp.$$" "$state"
}

# _feat_failed_in LOG: the feature whose stage failed, from BuildKit's plain
# progress (` > [feat-sql 3/5] RUN ...` above the error).
_feat_failed_in() {
  local n
  n=$(sed -nE 's/^ *> \[(feat|final)-([a-z0-9-]+)[] ].*/\2/p' "$1" | tail -1)
  [ -n "$n" ] || n=$(sed -nE 's/^#[0-9]+ \[(feat|final)-([a-z0-9-]+)[] ].*/\2/p' "$1" | tail -1)
  printf '%s' "${n:-fetch}"
}

# _feat_prune STATE_DIR KEEP...: remove composed and pinned-base tags that no
# state file, pending build or KEEP names. State files untouched for 30 days
# go first. docker rmi refuses an image a container still uses.
_feat_prune() {
  local sd=$1 keep f t
  shift
  keep=" $* "
  find "$sd" -maxdepth 1 -type f -mtime +30 -exec rm -f {} + 2>/dev/null || true
  find "$sd/.pending" -type f -mtime +0 -exec rm -f {} + 2>/dev/null || true
  for f in "$sd"/*; do
    [ -f "$f" ] || continue
    keep="$keep $(_feat_state_get "$f" tag) claude-code-base:$(_feat_state_get "$f" base | sed 's/^sha256://' | cut -c1-12) "
  done
  for f in "$sd"/.pending/*; do
    [ -f "$f" ] && keep="$keep claude-code-box:$(basename "$f") "
  done
  for t in $(docker images --format '{{.Repository}}:{{.Tag}}' claude-code-box 2>/dev/null) \
           $(docker images --format '{{.Repository}}:{{.Tag}}' claude-code-base 2>/dev/null); do
    _feat_has "$keep" "$t" || docker rmi "$t" >/dev/null 2>&1 || true
  done
}

# features_compose DIR BASE_IMAGE BOX_KEY NAMES: pick or build the image for
# NAMES (already resolved) on BASE_IMAGE. Sets FEATURES_IMAGE and
# FEATURES_HELD (the features that image holds). Returns 1 when no image can
# be run: the base is missing, or a build failed with no last good image.
features_compose() {
  local dir=$1 base=$2 key=$3 names=$4 id short sd state tag df log rc why missing errexit=
  FEATURES_IMAGE=$base FEATURES_HELD=$names
  if [ "${CLAUDE_DOCKER_COMPOSE:-}" = off ]; then FEATURES_HELD=off; return 0; fi
  [ -n "$names" ] || return 0
  if ! id=$(docker image inspect -f '{{.Id}}' "$base" 2>/dev/null); then
    _feat_err "base image $base not found; build it first (README: Build the image)"
    return 1
  fi
  short=$(printf '%s' "${id#sha256:}" | cut -c1-12)
  sd=$(_feat_state_dir)
  state=$(printf '%s' "${key:-_}" | tr -c 'A-Za-z0-9._-' '_')
  case "$state" in .*) state="_$state" ;; esac
  state="$sd/$state"
  mkdir -p "$sd/.pending" "${XDG_CACHE_HOME:-$HOME/.cache}/claude-docker"
  df=$(mktemp "${TMPDIR:-/tmp}/claude-docker-df.XXXXXX")
  features_dockerfile "$dir" "claude-code-base:$short" "$id" "$names" >"$df"
  tag=$(_feat_tag "$df" "$names" "$dir")

  if docker image inspect "$tag" >/dev/null 2>&1; then
    rm -f "$df"
    FEATURES_IMAGE=$tag
    if [ "$(_feat_state_get "$state" tag)" = "$tag" ]; then touch "$state"
    else _feat_write_state "$state" "$tag" "$id" "$names" "$dir"
    fi
    return 0
  fi

  why=$(_feat_changes "$state" "$id" "$names" "$dir")
  log="${XDG_CACHE_HOME:-$HOME/.cache}/claude-docker/build-${tag#claude-code-box:}.$$.log"
  _feat_err "building image for: ${names// /, }${why:+ ($why)}"
  [ -t 2 ] || _feat_err "build log: $log"
  docker tag "$base" "claude-code-base:$short"
  : >"$sd/.pending/${tag#claude-code-box:}"
  case $- in *e*) errexit=1; set +e ;; esac
  if [ -t 2 ]; then
    DOCKER_BUILDKIT=1 docker build --progress=plain -t "$tag" -f - "$dir" <"$df" 2>&1 | tee "$log" >&2
    rc=${PIPESTATUS[0]}
  else
    DOCKER_BUILDKIT=1 docker build --progress=plain -t "$tag" -f - "$dir" <"$df" >"$log" 2>&1
    rc=$?
  fi
  [ -n "$errexit" ] && set -e
  rm -f "$df"
  find "${XDG_CACHE_HOME:-$HOME/.cache}/claude-docker" -maxdepth 1 -name 'build-*.log' -mtime +7 \
    -exec rm -f {} + 2>/dev/null || true

  if [ "$rc" = 0 ]; then
    _feat_write_state "$state" "$tag" "$id" "$names" "$dir"
    rm -f "$sd/.pending/${tag#claude-code-box:}"
    FEATURES_IMAGE=$tag
    _feat_prune "$sd" "$tag" "claude-code-base:$short"
    return 0
  fi

  rm -f "$sd/.pending/${tag#claude-code-box:}"
  _feat_err "image build failed in feature '$(_feat_failed_in "$log")'; last lines of $log:"
  tail -n 25 "$log" | sed 's/^/  /' >&2
  local old
  old=$(_feat_state_get "$state" tag)
  if [ -n "$old" ] && docker image inspect "$old" >/dev/null 2>&1; then
    missing=$(_feat_missing "$state" "$names" "$dir")
    FEATURES_IMAGE=$old
    FEATURES_HELD=$(_feat_state_get "$state" features)
    [ "$(_feat_state_get "$state" base)" != "$id" ] && missing="${missing:+$missing, }base image (stale)"
    touch "$state"
    _feat_err "starting on this box's last good image $old (features: ${FEATURES_HELD// /, }); missing or stale: ${missing:-none}"
    return 0
  fi
  _feat_err "no last good image for this box; not starting"
  return 1
}
