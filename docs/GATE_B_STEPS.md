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

Prod is read over ssh with the LVRF key alone, as `lvrf_app` (the `DATABASE_URL` in `/srv/lvrf/.env`), inside
`BEGIN READ ONLY … ROLLBACK`. The backup is read only on the Mac, never restored on prod. `<T>` is the backup's time in
UTC (for example `2026-12-09 00:20:13+00`); `<dump>` is its file name.

### The standard method: every table against the backup (Brad, 9 Dec 2026)

Every table is compared with step 3's backup by row count and by the md5 of its rows, ordered by primary key. Every
difference must be a row Gate B named; every other table must be identical.

1. **Copy the backup to the Mac** and check it arrived whole:

   ```
   D=~/lvrf-backups/<dump>; scp -q -i ~/.ssh/id_ed25519_lvrf -o IdentitiesOnly=yes -o BatchMode=yes brad@72.60.69.221:/home/brad/<dump> $D && chmod 600 $D && shasum -a 256 $D | cut -c1-16
   ssh -i ~/.ssh/id_ed25519_lvrf -o IdentitiesOnly=yes -o BatchMode=yes brad@72.60.69.221 'sha256sum /home/brad/<dump> | cut -c1-16'
   ```

2. **Restore it into a scratch database on the Mac**, with the vector extension filtered out as
   `scripts/restore_prod_copy.sh` does:

   ```
   T=lvrf_gatec_backup; dropdb --if-exists $T && createdb $T && L=$(mktemp) && pg_restore --list $D | grep -vE '^[0-9]+; [0-9]+ [0-9]+ (EXTENSION|COMMENT) - (EXTENSION )?vector( |$)' > $L && pg_restore --no-owner --no-acl --exit-on-error -L $L -d $T $D; echo "restore $?"; rm -f $L
   ```

3. **Run the same query on both sides** (`tablemd5.sql`, below): on the scratch database with
   `psql -X -At -F'|' -d $T -f tablemd5.sql`, and on prod inside `BEGIN READ ONLY … ROLLBACK`. Then `diff` the two
   outputs. The query fixes the time zone to UTC, so timestamps print the same on both sides, and orders rows by primary
   key, so both sides are in one order; it prints any table without a primary key.

   ```
   SET TimeZone = 'UTC';
   SELECT string_agg(q, E'\nUNION ALL\n' ORDER BY t) || E'\nORDER BY 1' FROM (
     SELECT n.nspname||'.'||c.relname AS t,
       format('SELECT %L::text AS tbl, count(*) AS n, md5(coalesce(string_agg(x::text, E''\n'' ORDER BY %s), '''')) AS md5 FROM %I.%I x',
         n.nspname||'.'||c.relname,
         coalesce((SELECT string_agg(format('x.%I', a.attname), ', ' ORDER BY k.ord)
                   FROM pg_index i CROSS JOIN LATERAL unnest(i.indkey) WITH ORDINALITY k(attnum, ord)
                   JOIN pg_attribute a ON a.attrelid=i.indrelid AND a.attnum=k.attnum
                   WHERE i.indrelid=c.oid AND i.indisprimary), 'x::text'),
         n.nspname, c.relname) AS q
     FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
     WHERE n.nspname IN ('public','drizzle') AND c.relkind IN ('r','p')) s \gexec
   SELECT 'NO PRIMARY KEY: ' || coalesce(string_agg(n.nspname||'.'||c.relname, ', ' ORDER BY c.relname), 'none') FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname IN ('public','drizzle') AND c.relkind IN ('r','p') AND NOT EXISTS (SELECT 1 FROM pg_index i WHERE i.indrelid=c.oid AND i.indisprimary);
   ```

4. **For each table that differs, compare its rows:** `id|md5(x::text)` for every row on both sides, then `LC_ALL=C
   sort` each file and `LC_ALL=C comm -23` and `comm -13`. Sort on the Mac, not in either database: the Mac's collation
   differs from prod's, so the two databases sort text in different orders. Every row only in prod, and every row
   changed, must be one Gate B named; for a changed row, read the fields that changed.
5. **Keep the evidence** (the query, both outputs, the row comparison) in
   `~/lvrf-backups/regression-logs/<commit>-gatec/`, mode 600, with `SHA256SUMS`, and cite it from the record.

At §42 (9 Dec 2026) this compared 58 tables (the 57 in `public` and `drizzle.__drizzle_migrations`, every one with a
primary key), the three with no time column among them.

### The quick first pass: rows with a timestamp in the window

Before the comparison, this count gives a first look. It is not the proof: it misses a table with no time column and
an update that leaves every timestamp alone.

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

It counts every table's rows with **any** timestamp column at or after `<T>`. Read every non-zero table's rows:
- **`sessions`:** a session created or revoked at or after `<T>` is a write. **A moved `last_seen_at` is an expected app
  write:** the session being used, with its sliding `expires_at`. It belongs to a session used during Gate B, and the
  backup comparison shows it as a changed row. A row counted only because its `expires_at` or `absolute_expires_at`,
  set before `<T>`, falls after it was not written in the window.
- **`engagements`:** a `renewal_date` after `<T>` is a date, not a write; `created_at`, `updated_at` and `deleted_at`
  are.

### The named rows, and the deployed box

```
SELECT left(id::text,8), person_id, created_at, last_seen_at, revoked_at, user_agent FROM sessions WHERE created_at >= '<T>' OR revoked_at >= '<T>' OR last_seen_at >= '<T>' ORDER BY created_at;
SELECT left(d.id::text,8), left(d.value_run_id::text,8), d.kind, d.lens, p.full_name, d.rendered_at FROM record_documents d LEFT JOIN persons p ON p.id=d.rendered_by_person_id WHERE d.rendered_at >= '<T>' ORDER BY d.rendered_at;
SELECT a.id, a.table_name, a.operation, left(a.record_id::text,8), p.full_name, a.at FROM audit_log a LEFT JOIN persons p ON p.id=a.actor_person_id WHERE a.at >= '<T>' ORDER BY a.at;
SELECT count(*) FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname='public' AND NOT t.tgisinternal AND t.tgenabled='D';
SELECT md5(prosrc) FROM pg_proc WHERE proname='lvrf_story_record_guard';
```

with the trigger count, health and stories check of step 6, and on the box `git -C /srv/lvrf rev-parse HEAD` and the
migration count. Time filters elsewhere: `audit_log.at`, `refusals.refused_at`.
