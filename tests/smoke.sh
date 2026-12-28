#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd -P)"
tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/api-docs-smoke.XXXXXX")"
trap 'rm -rf "$tmpdir"' EXIT

# --- upsert_body.sh ---
body="$tmpdir/body.md"
printf '%s\n' "## Purpose" "" "hello" >"$body"
out="$("$root/upsert-pr-body/upsert_body.sh" \
  --body-file "$body" \
  --main-url "https://example.github.io/repo/docs/" \
  --pr-url "https://example.github.io/repo/pr-preview/pr-1/docs/")"
grep -q 'api-docs-preview:start' <<<"$out"
grep -q 'This PR: https://example.github.io/repo/pr-preview/pr-1/docs/' <<<"$out"
grep -q 'hello' <<<"$out"
[[ "$(tail -n1 <<<"$out")" == "<!-- api-docs-preview:end -->" ]]

printf '%s\n' "$out" >"$body"
out2="$("$root/upsert-pr-body/upsert_body.sh" \
  --body-file "$body" \
  --main-url "https://example.github.io/repo/docs/" \
  --pr-url "https://example.github.io/repo/pr-preview/pr-2/docs/")"
grep -q 'pr-2' <<<"$out2"
[[ "$(grep -c 'api-docs-preview:start' <<<"$out2")" -eq 1 ]]

# --- build-site (swagger) ---
spec="$tmpdir/openapi.json"
cat >"$spec" <<'EOF'
{"openapi":"3.0.3","info":{"title":"Smoke","version":"0.0.1"},"paths":{}}
EOF
site="$tmpdir/site-swagger"
"$root/build-site/build.sh" --openapi "$spec" --out "$site" --title "Smoke API" --renderer swagger
[[ -f "$site/docs/index.html" ]]
[[ -f "$site/docs/openapi.json" ]]
[[ -f "$site/docs/swagger-ui-bundle.js" ]]
[[ -f "$site/.nojekyll" ]]
grep -q 'supportedSubmitMethods: \[\]' "$site/docs/index.html"
grep -q './openapi.json' "$site/docs/index.html"

# --- build-site (redocly / Redoc 3 + inlineBundle) ---
site_redoc="$tmpdir/site-redocly"
"$root/build-site/build.sh" --openapi "$spec" --out "$site_redoc" --title "Smoke API" --renderer redocly
[[ -f "$site_redoc/docs/index.html" ]]
[[ -f "$site_redoc/docs/openapi.json" ]]
[[ ! -e "$site_redoc/docs/swagger-ui-bundle.js" ]]
grep -qiE 'redoc|rebilly' "$site_redoc/docs/index.html"
grep -q 'type="module"' "$site_redoc/docs/index.html"
# Inline bundle: no Redoc CDN script; file is large enough to hold the embed.
! grep -qE 'src="https://cdn\.redoc\.ly/' "$site_redoc/docs/index.html"
[[ "$(wc -c <"$site_redoc/docs/index.html")" -gt 100000 ]]

# --- build-site (both) ---
site_both="$tmpdir/site-both"
"$root/build-site/build.sh" --openapi "$spec" --out "$site_both" --title "Smoke API" --renderer both
[[ -f "$site_both/docs/swagger-ui-bundle.js" ]]
[[ -f "$site_both/redoc/index.html" ]]
grep -qiE 'redoc|rebilly' "$site_both/redoc/index.html"

# --- upsert-deployments select_ids ---
fix="$root/tests/fixtures/deployments-sample.json"
sel="$root/upsert-deployments/select_ids.sh"

# replace feat/demo: keep newest (100), delete 90 and 80
got="$("$sel" --ref feat/demo --mode replace <"$fix")"
[[ "$got" == $'90\n80' ]]

# purge feat/demo: delete all three
got="$("$sel" --ref feat/demo --mode purge <"$fix")"
[[ "$got" == $'100\n90\n80' ]]

# replace main: match short + refs/heads/main; keep 70, delete 60
got="$("$sel" --ref main --mode replace <"$fix")"
[[ "$got" == $'60' ]]

# protect main while purging a PR branch: never emit main ids
got="$("$sel" --ref feat/demo --mode purge --protect-ref main <"$fix")"
[[ "$got" == $'100\n90\n80' ]]
got="$("$sel" --ref feat/demo --mode replace --protect-ref main <"$fix")"
[[ "$got" == $'90\n80' ]]

# protect-ref equals --ref: still allow replacing old main
got="$("$sel" --ref main --mode replace --protect-ref main <"$fix")"
[[ "$got" == $'60' ]]

# empty / no match
got="$("$sel" --ref nonexistent --mode purge <"$fix")"
[[ -z "$got" ]]

# --- assemble/merge_site.sh ---
merge="$root/assemble/merge_site.sh"
chmod +x "$merge"
assert_file_eq() {
  local path="$1" want="$2"
  [[ -f "$path" ]] || { echo "error: missing $path" >&2; exit 1; }
  local got
  got="$(cat "$path")"
  [[ "$got" == "$want" ]] || {
    echo "error: $path expected '$want' got '$got'" >&2
    exit 1
  }
}

base_site="$tmpdir/site-base"
overlay_pr="$tmpdir/site-overlay-pr"
overlay_main="$tmpdir/site-overlay-main"
merged="$tmpdir/site-merged"
merged2="$tmpdir/site-merged2"
merged3="$tmpdir/site-merged3"

mkdir -p "$base_site/docs" "$base_site/pr-preview/pr-1/docs" "$base_site/pr-preview/pr-2/docs"
echo main-v1 >"$base_site/docs/index.html"
echo pr1-v1 >"$base_site/pr-preview/pr-1/docs/index.html"
echo pr2-v1 >"$base_site/pr-preview/pr-2/docs/index.html"
: >"$base_site/.nojekyll"

mkdir -p "$overlay_pr/pr-preview/pr-1/docs"
echo pr1-v2 >"$overlay_pr/pr-preview/pr-1/docs/index.html"

"$merge" --base "$base_site" --out "$merged" --overlay "$overlay_pr"
assert_file_eq "$merged/pr-preview/pr-1/docs/index.html" "pr1-v2"
assert_file_eq "$merged/pr-preview/pr-2/docs/index.html" "pr2-v1"
assert_file_eq "$merged/docs/index.html" "main-v1"
[[ -f "$merged/.nojekyll" ]]

mkdir -p "$overlay_main/docs"
echo main-v2 >"$overlay_main/docs/index.html"
: >"$overlay_main/.nojekyll"
# Same path for base and out (in-place style used by publish).
"$merge" --base "$merged" --out "$merged" --overlay "$overlay_main"
assert_file_eq "$merged/docs/index.html" "main-v2"
assert_file_eq "$merged/pr-preview/pr-1/docs/index.html" "pr1-v2"
assert_file_eq "$merged/pr-preview/pr-2/docs/index.html" "pr2-v1"

"$merge" --base "$merged" --out "$merged2" --remove-pr 1
[[ ! -e "$merged2/pr-preview/pr-1" ]]
[[ -d "$merged2/pr-preview/pr-2" ]]
assert_file_eq "$merged2/docs/index.html" "main-v2"

empty_base="$tmpdir/empty-base"
mkdir -p "$empty_base"
boot="$tmpdir/site-boot"
"$merge" --base "$empty_base" --out "$boot" --overlay "$overlay_pr"
assert_file_eq "$boot/pr-preview/pr-1/docs/index.html" "pr1-v2"
[[ ! -e "$boot/docs" ]]

# In-place remove
"$merge" --base "$merged" --out "$merged3" --overlay "$overlay_pr"
"$merge" --base "$merged3" --out "$merged3" --remove-pr 1
[[ ! -e "$merged3/pr-preview/pr-1" ]]
assert_file_eq "$merged3/pr-preview/pr-2/docs/index.html" "pr2-v1"

# --- assemble/select_pages_artifact.sh ---
sel_art="$root/assemble/select_pages_artifact.sh"
chmod +x "$sel_art"
art_fix="$root/tests/fixtures/pages-artifacts-sample.json"
got="$("$sel_art" <"$art_fix")"
[[ "$got" == "10" ]]
got="$("$sel_art" --exclude-run-id 100 <"$art_fix")"
[[ "$got" == "9" ]]
got="$("$sel_art" --name nonexistent <"$art_fix")"
[[ -z "$got" ]]

# --- assemble/fetch_pages_base.sh (upload-pages-artifact zip layout) ---
fetch="$root/assemble/fetch_pages_base.sh"
chmod +x "$fetch"
mini="$tmpdir/mini-site"
mkdir -p "$mini/docs" "$mini/pr-preview/pr-9/docs"
echo main-base >"$mini/docs/index.html"
echo pr9 >"$mini/pr-preview/pr-9/docs/index.html"
: >"$mini/.nojekyll"
tar_dir="$tmpdir/tar-wrap"
mkdir -p "$tar_dir"
tar -cf "$tar_dir/artifact.tar" -C "$mini" .
zip_path="$tmpdir/pages-artifact.zip"
(cd "$tar_dir" && zip -q "$zip_path" artifact.tar)
fetched="$tmpdir/fetched-base"
"$fetch" --from-zip "$zip_path" --out "$fetched"
assert_file_eq "$fetched/docs/index.html" "main-base"
assert_file_eq "$fetched/pr-preview/pr-9/docs/index.html" "pr9"
[[ -f "$fetched/.nojekyll" ]]

# Non-site zip -> exit 3
bad_zip="$tmpdir/not-a-site.zip"
echo junk >"$tmpdir/junk.txt"
(cd "$tmpdir" && zip -q "$bad_zip" junk.txt)
bad_out="$tmpdir/bad-fetch"
set +e
"$fetch" --from-zip "$bad_zip" --out "$bad_out"
fetch_rc=$?
set -e
[[ "$fetch_rc" -eq 3 ]] || {
  echo "error: expected exit 3 for non-site zip, got $fetch_rc" >&2
  exit 1
}

# --- assemble/fetch_pages_base.sh artifact listing (stubbed gh) ---
# Padded so accumulated pages exceed Linux's 128 KiB per-argument limit.
list_stub="$tmpdir/list-stub"
mkdir -p "$list_stub"
cat >"$list_stub/gh" <<'STUB'
#!/usr/bin/env bash
case "$2" in
  */artifacts/*/zip) echo "$2" >"$ZIP_LOG"; cat "$ZIP_FIXTURE"; exit ;;
esac
page="${2##*page=}"
first=$(((page - 1) * 100))
last=$((page * 100 < TOTAL ? page * 100 : TOTAL))
# Newest first, like the API: id 1000 is the newest.
jq -nc --argjson first "$first" --argjson last "$last" '
  [range($first; $last) | {
    id: (1000 - .), name: "github-pages", expired: false,
    created_at: (1800000000 - . | todate), workflow_run: {id: (5000 - .)},
    pad: ("x" * 1500)
  }]'
STUB
chmod +x "$list_stub/gh"
for total in 0 16 116 216; do
  listed="$tmpdir/listed-$total"
  zip_log="$tmpdir/zip-$total.log"
  : >"$zip_log"
  set +e
  # Empty stdin, as on a CI runner. Run 5000 is the current run, so id 999 wins.
  PATH="$list_stub:$PATH" TOTAL="$total" ZIP_FIXTURE="$zip_path" ZIP_LOG="$zip_log" \
    "$fetch" --repo o/r --out "$listed" --exclude-run-id 5000 </dev/null >/dev/null 2>&1
  list_rc=$?
  set -e
  want_rc=0
  [[ "$total" -eq 0 ]] && want_rc=3
  [[ "$list_rc" -eq "$want_rc" ]] || {
    echo "error: $total artifacts: expected exit $want_rc, got $list_rc" >&2
    exit 1
  }
  if [[ "$total" -gt 0 ]]; then
    [[ "$(cat "$zip_log")" == "repos/o/r/actions/artifacts/999/zip" ]]
    assert_file_eq "$listed/docs/index.html" "main-base"
  fi
done

# --- upsert.sh stale-ref sweep (stubbed gh) ---
# Orphaned refs (no branch/tag) are purged even when the event ref is unrelated;
# live branches, tags, protected refs and unfinished deployments are kept.
stub="$tmpdir/stub-bin"
mkdir -p "$stub"
cat >"$stub/gh" <<'STUB'
#!/usr/bin/env bash
echo "gh $*" >>"$GH_LOG"
case "$*" in
  *"/deployments?"*) cat "$FIXTURE" ;;
  *"/deployments/8/statuses?"*) echo in_progress ;;
  *"/statuses?"*) echo success ;;
  *"/branches?"*) printf 'main\nfix/live\n' ;;
  *"/tags?"*) printf 'v1.0.0\n' ;;
esac
STUB
chmod +x "$stub/gh"
sweep_fixture="$tmpdir/sweep.json"
cat >"$sweep_fixture" <<'JSON'
[
 {"id":1,"ref":"main","environment":"github-pages"},
 {"id":2,"ref":"main","environment":"github-pages"},
 {"id":3,"ref":"feat/ai-usage","environment":"github-pages"},
 {"id":4,"ref":"fix/live","environment":"github-pages"},
 {"id":5,"ref":"fix/live","environment":"github-pages"},
 {"id":6,"ref":"v1.0.0","environment":"github-pages"},
 {"id":7,"ref":"feat/gone","environment":"github-pages"},
 {"id":8,"ref":"feat/deploying","environment":"github-pages"}
]
JSON
export GH_LOG="$tmpdir/gh.log" FIXTURE="$sweep_fixture"
: >"$GH_LOG"
PATH="$stub:$PATH" "$root/upsert-deployments/upsert.sh" \
  --owner o --repo r --ref feat/ai-usage --mode purge --protect-ref main >/dev/null
deleted="$(grep -- '-X DELETE' "$GH_LOG" | sed -E 's#.*/deployments/([0-9]+)$#\1#' | sort -n | tr '\n' ' ')"
[[ "$deleted" == "3 7 " ]] || { echo "error: sweep deleted '$deleted', want '3 7 '" >&2; exit 1; }
unset GH_LOG FIXTURE

# --- assemble.sh mode validation ---
assemble="$root/assemble/assemble.sh"
chmod +x "$assemble"
if "$assemble" --out "$tmpdir/bad-mode" --repo owner/name --export-command 'true' --mode nope 2>/dev/null; then
  echo "error: assemble should reject bad --mode" >&2
  exit 1
fi
if "$assemble" --out "$tmpdir/bad-pr" --repo owner/name --export-command 'true' --mode pr 2>/dev/null; then
  echo "error: assemble --mode pr should require --pr" >&2
  exit 1
fi

# --- publish.yml runs its helpers from its own commit, so caller pins hold ---
publish="$root/.github/workflows/publish.yml"
if grep -nE 'dytsou/fastAPI-docs-pages|ref: (main|v[0-9])' "$publish"; then
  echo "error: publish.yml must not use a floating ref for its own helpers" >&2
  exit 1
fi
[[ "$(grep -cF 'ref: ${{ job.workflow_sha }}' "$publish")" -eq 3 ]]

# --- publish.yml queues runs; without queue: max GitHub cancels pending ones ---
[[ "$(grep -cE '^ +group: api-docs-pages-(build|deploy)$' "$publish")" -eq 2 ]]
[[ "$(grep -cE '^ +queue: max$' "$publish")" -eq 2 ]]

echo "smoke ok"
