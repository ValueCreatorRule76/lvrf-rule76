# Gate B steps (the snippets to copy from)

The steps Brad runs on the box for a slice's Gate B, and the read-only Gate C that follows. Each slice's Gate B is
written from this file, never from the last slice's message: §42's Gate B was handed a stories check against a table
that does not exist (`stories`, `is_current`, `created_at`), copied forward from §41's (Brad, 9 Dec 2026). Every query
here was run on prod, read-only, on 9 Dec 2026 at `9354d36`.

**Expected figures are not restated here.** Each Gate B states its own, from the last Gate C in `BUILD_STATUS.md` and
the slice's Gate A record: the box's HEAD before the pull, the TOC count, the migration count and newest file, the
trigger count, the guard's md5, the bundle names, size and sha256, the story rows.

**Rules that bind every Gate B** (`CLAUDE.md`):
- Run each step in order; **if anything differs, stop there** and send the output.
- **No rollback or other contingency command** goes in the same message as the steps.
- Brad runs every box step. Claude reads prod only read-only (rule 9), as `lvrf_app`, with the LVRF key alone.
- **A step that asks Brad to act in the browser names every row the act writes,** and Gate C counts them: signing in
  writes a session; Sign out revokes one; a value case's Print button writes a `print_request` (a `record_documents`
  row, with its audit row); Cmd+P writes nothing.

## 1. On the Mac: confirm main

```
cd ~/Development/Rule76/lvrf-rule76 && git --no-pager fetch -q && git --no-pager log --oneline -1 origin/main
```

## 2. ssh to the box, LVRF key only

```
ssh -i ~/.ssh/id_ed25519_lvrf -o IdentitiesOnly=yes brad@72.60.69.221
```

Never the CVAF key, never the `cvaf` alias.

## 3. Back up before deploying (rule 8)

```
cd /srv/lvrf && git --no-pager log --oneline -1
F=~/lvrf-pre-<slice>-$(date -u +%Y%m%dT%H%M%SZ).dump && sudo -u postgres pg_dump -Fc lvrf > "$F" && chmod 600 "$F" && echo "$F"
pg_restore -l "$F" | grep -vc '^;'
```

No `umask` in a paste (it persists and makes the built client unreadable to Caddy). `pg_restore -l` runs as brad,
never `sudo -u postgres` (the dump is mode 600 to brad). The backup's time is Gate C's start.

## 4. Pull, and count the migrations

```
cd /srv/lvrf && git pull --ff-only && git --no-pager log --oneline -1 && ls db/drizzle/*.sql | wc -l && ls db/drizzle/*.sql | tail -1
```

## 4b. Only for a slice with a migration

The migrate URL is `MIGRATE_DATABASE_URL=` in `~/.lvrf_migrate.env`, never `DATABASE_URL=`. Ownership and hardening are
re-run after every migration, even one that adds no table or trigger.

```
cd /srv/lvrf && DATABASE_URL="$(grep '^MIGRATE_DATABASE_URL=' ~/.lvrf_migrate.env | cut -d= -f2-)" npx drizzle-kit migrate
sudo -u postgres psql -d lvrf -X -q -v ON_ERROR_STOP=1 -f db/ownership.sql; echo "ownership exit $?"
sudo -u postgres psql -d lvrf -X -q -v ON_ERROR_STOP=1 -f db/hardening.sql > ~/lvrf_hardening_<slice>.log 2>&1; echo "hardening exit $?"; grep -c ERROR ~/lvrf_hardening_<slice>.log
```

## 5. Deploy

```
cd /srv/lvrf && ./scripts/lvrf-deploy.sh
```

Expect `npm ci` without error; steps 5b, 5c and 5d passed; drift none; ownership clean; health 200 with `actor_header`
off and `ai_research` off; the 401 checks; the bundle names; a last line of `deploy OK`.

## 6. Read-only checks, after the deploy

Run these after step 5, on the deployed box, not before it.

```
sudo -u postgres psql -d lvrf -XAt -c "SELECT count(DISTINCT t.tgname) FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid JOIN pg_namespace n ON n.oid = c.relnamespace WHERE n.nspname = 'public' AND NOT t.tgisinternal"
curl -s http://127.0.0.1:3001/api/health; echo
sudo -u postgres psql -d lvrf -XAt -c "SELECT left(id::text, 8), CASE WHEN withdrawn_at IS NULL THEN 'current' ELSE 'withdrawn' END, payload_hash = encode(sha256(convert_to(payload::text, 'UTF8')), 'hex') FROM story_records ORDER BY issued_at"
cd /srv/lvrf/client/dist/assets && wc -c <bundle>.js && sha256sum <bundle>.js | cut -c1-16 && for t in "<phrase 1>" "<phrase 2>"; do printf '%s: ' "$t"; grep -o "$t" <bundle>.js | wc -l; done
```

- **Triggers:** `count(DISTINCT tgname)` from `pg_trigger`. Never `information_schema.triggers` (as `lvrf_app` it hides
  triggers on tables it can only read) and never `count(*)` without `DISTINCT`.
- **Stories:** `story_records`, not `stories`; current means `withdrawn_at IS NULL`; every row's last column is `t`
  (its `payload_hash` recomputes from its payload).
- **Bundle phrases:** a phrase the page builds at render (from pieces) is not in the bundle whole; grep a piece that is.

## 7. Brad's look

Each slice's Gate B lists its look, and for every act the rows it writes. Sign out revokes one session; sign-in
writes one; a value case's Print button writes one `print_request` (note its short id); Cmd+P writes nothing.

## Gate C (read-only, by Claude)

Run over ssh with the LVRF key alone, as `lvrf_app` (the `DATABASE_URL` in `/srv/lvrf/.env`), inside
`BEGIN READ ONLY … ROLLBACK`. Replace `<T>` with the backup's time in UTC (for example `2026-12-09 00:20:13+00`).

```
ssh -i ~/.ssh/id_ed25519_lvrf -o IdentitiesOnly=yes -o BatchMode=yes brad@72.60.69.221 'cd /srv/lvrf && set -a && . ./.env && set +a && psql "$DATABASE_URL" -X -At -F" | " -v ON_ERROR_STOP=1' <<'SQL'
BEGIN READ ONLY;
SELECT string_agg(q, E'\nUNION ALL\n' ORDER BY t) || E'\nORDER BY 1' FROM (
  SELECT c.relname AS t,
    format('SELECT %L::text AS tbl, count(*) FILTER (WHERE %s) AS since, count(*) AS total FROM public.%I', c.relname,
      string_agg(format('%I >= %L::timestamptz', a.attname, '<T>'), ' OR '), c.relname) AS q
  FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
  JOIN pg_attribute a ON a.attrelid=c.oid AND a.attnum>0 AND NOT a.attisdropped AND a.atttypid IN ('timestamptz'::regtype,'timestamp'::regtype)
  WHERE n.nspname='public' AND c.relkind IN ('r','p') AND has_table_privilege(c.oid,'SELECT')
  GROUP BY c.relname) s \gexec
SELECT 'NO TIME COLUMN: ' || string_agg(c.relname, ', ' ORDER BY c.relname) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE n.nspname='public' AND c.relkind IN ('r','p') AND NOT EXISTS (SELECT 1 FROM pg_attribute a WHERE a.attrelid=c.oid AND a.attnum>0 AND NOT a.attisdropped AND a.atttypid IN ('timestamptz'::regtype,'timestamp'::regtype));
SELECT 'NO SELECT: ' || coalesce(string_agg(c.relname, ', '),'none') FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND c.relkind IN ('r','p') AND NOT has_table_privilege(c.oid,'SELECT');
ROLLBACK;
SQL
```

It counts, for every public table, the rows with **any** timestamp column at or after `<T>`. List every table with its
count, the zeros included, then **read every non-zero table's rows** and account for each. Counts that are not writes,
seen at §42's Gate C:
- `sessions`: `expires_at` and `absolute_expires_at` lie in the future for live sessions, and `last_seen_at` moves as a
  session is used. The writes are `created_at` and `revoked_at` at or after `<T>`.
- `engagements`: `renewal_date` may lie in the future. The writes are `created_at`, `updated_at`, `deleted_at`.

Then the rows themselves, and the deployed box:

```
SELECT left(id::text,8), person_id, created_at, last_seen_at, revoked_at FROM sessions WHERE created_at >= '<T>' OR revoked_at >= '<T>' ORDER BY created_at;
SELECT left(d.id::text,8), left(d.value_run_id::text,8), d.kind, d.lens, p.full_name, d.rendered_at FROM record_documents d LEFT JOIN persons p ON p.id=d.rendered_by_person_id WHERE d.rendered_at >= '<T>' ORDER BY d.rendered_at;
SELECT a.table_name, a.operation, left(a.record_id::text,8), p.full_name, a.at FROM audit_log a LEFT JOIN persons p ON p.id=a.actor_person_id WHERE a.at >= '<T>' ORDER BY a.at;
SELECT count(*) FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND NOT t.tgisinternal AND t.tgenabled='D';
SELECT md5(prosrc) FROM pg_proc WHERE proname='lvrf_story_record_guard';
```

with the trigger count, health and stories check of step 6, and on the box `git -C /srv/lvrf rev-parse HEAD` and the
migration count. Time filters elsewhere: `audit_log.at`, `refusals.refused_at`.
