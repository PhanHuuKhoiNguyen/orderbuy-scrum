#!/usr/bin/env bash
# Import the reviewed demo into a NEW database, preserving the original database.
set -euo pipefail
umask 077
dump=${1:?Usage: bash import-demo.sh /path/to/qros_demo.sql}
[[ -f $dump ]] || { echo 'SQL file not found' >&2; exit 1; }
expected=9b90a28ce5178f87e4fa8659fc7600777724f22d28f3ee51dda6e361dfd244e0
actual=$(sha256sum "$dump" | cut -d' ' -f1)
[[ $actual == "$expected" ]] || { echo 'STOP: SQL differs from reviewed dump' >&2; exit 1; }
k(){ kubectl -n order-qr "$@"; }
db(){ k exec -i postgres-0 -- psql -X -v ON_ERROR_STOP=1 -U postgres -d "$1" "${@:2}"; }
kubectl config current-context
k rollout status statefulset/postgres --timeout=2m
k rollout status deployment/backend --timeout=2m
stamp=$(date -u +%Y%m%d%H%M%S)
work="$HOME/order-qr-backups/$stamp"
mkdir -p "$work"
k get configmap runtime -o json > "$work/runtime.json"
old_db=$(python3 -c 'import json,sys;from urllib.parse import urlsplit;d=json.load(open(sys.argv[1]))["data"];print(urlsplit(d["DB_URL"].removeprefix("jdbc:")).path.lstrip("/"))' "$work/runtime.json")
[[ $old_db =~ ^[a-zA-Z0-9_]+$ ]] || { echo 'STOP: unexpected DB name' >&2; exit 1; }
new_db="qros_demo_$stamp"
echo "Backing up $old_db to $work/database.sql.gz"
k exec postgres-0 -- pg_dump -U postgres -d "$old_db" | gzip > "$work/database.sql.gz"
gzip -t "$work/database.sql.gz"
history_sql="SELECT version, script, checksum, success FROM public.flyway_schema_history ORDER BY installed_rank"
db "$old_db" -At -c "$history_sql" > "$work/current-history.txt"
[[ -s $work/current-history.txt ]] || { echo 'STOP: missing current migration history' >&2; exit 1; }
db postgres -c "CREATE DATABASE $new_db OWNER qros;"
echo "Restoring reviewed dump into $new_db (original database remains intact)"
# Dump includes DROP statements, all restricted to the NEW database by -d.
# Give qros ownership of tables, sequences and functions. Extension remains postgres-owned.
sed -E 's/ OWNER TO postgres;$/ OWNER TO qros;/' "$dump" |
  k exec -i postgres-0 -- psql -X -q -v ON_ERROR_STOP=1 -U postgres -d "$new_db" -1 -f - > "$work/restore.log" 2>&1
db "$new_db" -At -c "$history_sql" > "$work/demo-history.txt"
if ! diff -u "$work/current-history.txt" "$work/demo-history.txt"; then
  echo "STOP: migration history/checksums differ. Backend still uses $old_db. Preserve $work for diagnosis." >&2
  exit 1
fi
db "$new_db" -c "SELECT role, count(*) FROM public.users WHERE NOT is_deleted GROUP BY role; SELECT count(*) AS menu_items FROM public.menu_item; SELECT count(*) AS orders FROM public.orders;"
# Capture previous ConfigMap keys to roll back only the three changed settings.
python3 - "$work/runtime.json" "$work/rollback.json" <<'PY'
import json,sys
data=json.load(open(sys.argv[1]))['data']
keys=('DB_URL','DB_NAME','APP_CACHE_PREFIX')
with open(sys.argv[2],'w') as f:
    json.dump({'data':{key:data.get(key) for key in keys}},f)
PY
switched=false
rollback(){
  result=$?
  trap - EXIT
  if [[ $result != 0 && $switched == true ]]; then
    echo "Import rollout failed. Restoring backend configuration for $old_db." >&2
    k patch configmap runtime --type=merge --patch-file "$work/rollback.json" || true
    k rollout restart deployment/backend || true
    k rollout status deployment/backend --timeout=8m || true
  fi
  exit "$result"
}
trap rollback EXIT
switched=true
k patch configmap runtime --type=merge -p "{\"data\":{\"DB_URL\":\"jdbc:postgresql://postgres:5432/$new_db\",\"DB_NAME\":\"$new_db\",\"APP_CACHE_PREFIX\":\"qros:demo:$stamp:\"}}"
k rollout restart deployment/backend
k rollout status deployment/backend --timeout=8m
k get pods
# Persist the effective database configuration beside this script to avoid a later
# apply of config.yaml switching the application back to the empty database.
config_file="$(dirname "$(readlink -f "$0")")/config.yaml"
if [[ -f $config_file ]]; then
  cp "$config_file" "$work/config.yaml.before-import"
  python3 - "$config_file" "$new_db" "$stamp" <<'PY'
import pathlib,re,sys
path=pathlib.Path(sys.argv[1])
database,stamp=sys.argv[2:]
text=path.read_text()
for key,value in {
    'DB_URL':f'jdbc:postgresql://postgres:5432/{database}',
    'DB_NAME':database,
    'APP_CACHE_PREFIX':f'qros:demo:{stamp}:',
}.items():
    line=f'  {key}: "{value}"'
    pattern=rf'^  {key}:.*$'
    text=re.sub(pattern,lambda _:line,text,flags=re.M) if re.search(pattern,text,re.M) else text.rstrip()+'\n'+line+'\n'
temporary=path.with_suffix('.yaml.import-tmp')
temporary.write_text(text)
temporary.replace(path)
PY
fi
echo "SUCCESS: backend now uses $new_db"
echo "Original database preserved: $old_db"
echo "Backup and rollback configuration: $work"
echo "Local configuration updated: $config_file (if present). Keep the new settings when syncing manifests."
echo 'Test manager login and refresh the browser. Demo data includes historical orders.'
