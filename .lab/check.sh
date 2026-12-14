#!/usr/bin/env bash
# SQL Intermediate lab check (F04 SQL, Intermediate; repository sql-design-lab). Runs in GitHub Actions on every push
# and on demand (with a PostgreSQL service container), and locally with:   bash .lab/check.sh
# It creates scratch databases (and removes them at the end), runs YOUR schema.sql, loads .lab/seed-data.sql and a
# second data set, tries bad rows, runs your indexes.sql, your reports/r1.sql .. r5.sql and checks explain.md.
# It prints one PASS or FAIL line per requirement. Exits non-zero if anything fails. It never changes your repository.
cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)" || exit 1
REPO=$(pwd)
export LC_ALL=C
FAILS=0
ANN=${GITHUB_ACTIONS:-}

pass() { printf 'PASS  %s\n' "$1"; }
fail() { # $1 what was wrong, $2 how to fix
  FAILS=$((FAILS + 1))
  printf 'FAIL  %s\n      How to fix: %s\n' "$1" "$2"
  if [ -n "$ANN" ]; then printf '::error title=Lab check::%s How to fix: %s\n' "$1" "$2"; fi
}
plain() { # SQLSTATE -> plain words
  case "$1" in
    23502) echo "a required column was left empty (NOT NULL)" ;;
    23001) echo "a row that is still used was removed (RESTRICT)" ;;
    23503) echo "a row points at a row that does not exist, or a row that is still used was removed (FOREIGN KEY)" ;;
    23505) echo "a value that must be unique was used twice (UNIQUE or PRIMARY KEY)" ;;
    23514) echo "a value broke a CHECK rule" ;;
    42703) echo "a column named in the task does not exist (check the column names)" ;;
    42P01) echo "a table named in the task does not exist (check the table names)" ;;
    22P02|22007|22008) echo "a value has the wrong type" ;;
    428C9) echo "a column is GENERATED ALWAYS and refused an explicit value" ;;
    "") echo "no error code" ;;
    *) echo "an error with code $1" ;;
  esac
}

# --- 0. PostgreSQL must be reachable --------------------------------------------------------------------------------
ADMIN_DB=${PGDATABASE:-postgres}
if ! command -v psql >/dev/null 2>&1; then
  printf 'FAIL  no psql found on this machine\n      How to fix: brew install postgresql@19 && brew services start postgresql@19, then add its bin folder to your PATH (section 0 of the SQL course, step 2) or run /opt/homebrew/opt/postgresql@19/bin/psql --version to test, open a new Terminal window and run this check again. The run on GitHub is the official result.\n'
  exit 1
fi
if ! psql -X -q -d "$ADMIN_DB" -c 'SELECT 1' >/dev/null 2>&1; then
  printf 'FAIL  cannot connect to a PostgreSQL server (database "%s")\n      How to fix: start the server (brew services start postgresql@19), check with pg_isready, then run this check again. The run on GitHub is the official result.\n' "$ADMIN_DB"
  exit 1
fi

SCN=$(mktemp -d "${TMPDIR:-/tmp}/sql-design-lab.XXXXXX") || exit 1
SUFFIX="$$_$(date +%s)"
DB_S="lab_s_$SUFFIX"   # your schema + the sample rows (bad-row probes and reports run here)
DB_V="lab_v_$SUFFIX"   # your schema + the second data set (reports only)
DB_X="lab_x_$SUFFIX"   # your schema + sample rows + your indexes + about 20000 generated rows (the plan check)
cleanup() {
  psql -X -q -d "$ADMIN_DB" -c "DROP DATABASE IF EXISTS $DB_S" -c "DROP DATABASE IF EXISTS $DB_V" -c "DROP DATABASE IF EXISTS $DB_X" >/dev/null 2>&1
  rm -rf "$SCN"
}
trap cleanup EXIT
for d in "$DB_S" "$DB_V" "$DB_X"; do
  if ! psql -X -q -v ON_ERROR_STOP=1 -d "$ADMIN_DB" -c "CREATE DATABASE $d" >/dev/null 2>"$SCN/err"; then
    cat "$SCN/err"
    printf 'FAIL  could not create a scratch database\n      How to fix: your PostgreSQL user needs the CREATEDB right; on a Mac installed with Homebrew your own user has it\n'
    exit 1
  fi
done
for f in seed-data.sql seed-data-variant.sql; do
  [ -f "$REPO/.lab/$f" ] || { printf 'FAIL  .lab/%s is missing\n      How to fix: restore the kit with git checkout -- .lab\n' "$f"; exit 1; }
done

has_code() { [ -f "$1" ] && grep -v '^[[:space:]]*--' "$1" | grep -q '[^[:space:]]'; }
sqlerr() { grep -m1 -E 'ERROR' "$1" | cut -c1-160; }

# --- 1. schema.sql: structure ----------------------------------------------------------------------------------------
SCHEMA_OK=0
if [ ! -f schema.sql ]; then
  fail "schema.sql is missing" "copy the starter files (cp -rn .lab/starter/. .) and write CREATE TABLE statements in schema.sql"
elif ! has_code schema.sql; then
  fail "schema.sql has no statements yet (only comments)" "write the five CREATE TABLE statements below the comment lines (the contract is in .lab/README.md)"
else
  ok=1
  for d in "$DB_S" "$DB_V" "$DB_X"; do
    if ! psql -X -q -v ON_ERROR_STOP=1 -d "$d" -f schema.sql >"$SCN/schema.out" 2>"$SCN/schema.err"; then
      msg=$(sqlerr "$SCN/schema.err")
      fail "schema.sql did not run on an empty database: ${msg:-see psql}" "create an empty database (createdb mylab) and run  psql -d mylab -v ON_ERROR_STOP=1 -f schema.sql ; fix the first error. A table must be created before another table points at it, and the file must not need data that is not there"
      ok=0; break
    fi
  done
  if [ "$ok" = 1 ]; then
    psql -X -At -d "$DB_S" -c "SELECT table_name || '.' || column_name || ':' || data_type || ':' || is_nullable FROM information_schema.columns c JOIN information_schema.tables t USING (table_schema, table_name) WHERE table_schema = 'public' AND t.table_type = 'BASE TABLE' ORDER BY 1" >"$SCN/cols.got"
    sort <<'WANT' >"$SCN/cols.want"
company.id:integer:NO
company.name:text:NO
company.city:text:NO
job.id:integer:NO
job.company_id:integer:NO
job.title:text:NO
job.level:text:NO
job.salary_eur:integer:YES
job.posted_on:date:NO
skill.id:integer:NO
skill.name:text:NO
job_skill.job_id:integer:NO
job_skill.skill_id:integer:NO
application.id:integer:NO
application.job_id:integer:NO
application.applied_on:date:NO
application.status:text:NO
WANT
    sort -o "$SCN/cols.got" "$SCN/cols.got"
    if cmp -s "$SCN/cols.got" "$SCN/cols.want"; then
      pass "schema.sql creates company, job, skill, job_skill and application with the asked columns, types and NOT NULL"
      SCHEMA_OK=1
    else
      miss=$(comm -13 "$SCN/cols.got" "$SCN/cols.want" | tr '\n' ' ')
      extra=$(comm -23 "$SCN/cols.got" "$SCN/cols.want" | tr '\n' ' ')
      fail "the tables do not match the contract. Missing or different (table.column:type:nullable): ${miss:-none}. Not asked for: ${extra:-none}" "compare with the table in .lab/README.md: exactly these five tables and these columns (order does not matter), types integer, text and date, NOT NULL where the table says required, and no other tables or columns. The bad-row tests and the reports are skipped until this passes"
    fi
    pk=$(psql -X -At -d "$DB_S" -c "SELECT string_agg(t.relname || '(' || (SELECT string_agg(a.attname, ',' ORDER BY a.attname) FROM unnest(c.conkey) k JOIN pg_attribute a ON a.attrelid = c.conrelid AND a.attnum = k) || ')', ' ' ORDER BY t.relname) FROM pg_constraint c JOIN pg_class t ON t.oid = c.conrelid JOIN pg_namespace n ON n.oid = t.relnamespace WHERE c.contype = 'p' AND n.nspname = 'public'")
    if [ "$pk" = "application(id) company(id) job(id) job_skill(job_id,skill_id) skill(id)" ]; then
      pass "every table has the asked primary key (job_skill has a composite one)"
    else
      fail "primary keys found: [${pk:-none}]" "give company, job, skill and application a PRIMARY KEY on id, and job_skill a composite PRIMARY KEY (job_id, skill_id)"
    fi
  fi
fi

# --- 2. Bad rows, good rows, ON DELETE ------------------------------------------------------------------------------
if [ "$SCHEMA_OK" = 1 ]; then
  if ! psql -X -q -v ON_ERROR_STOP=1 -d "$DB_S" -f "$REPO/.lab/seed-data.sql" >/dev/null 2>"$SCN/err"; then
    msg=$(sqlerr "$SCN/err")
    fail "the sample rows (.lab/seed-data.sql) were refused by your schema: ${msg:-see psql}" "a rule in your schema.sql is stricter than the contract allows, for example a CHECK that rejects a valid level, a missing NULL for salary_eur, or an id column that cannot take the given values. Load the file by hand (psql -d mylab -f schema.sql -f .lab/seed-data.sql) and read the first error"
    SCHEMA_OK=0
  fi
fi
if [ "$SCHEMA_OK" = 1 ]; then
  probe() { # $1 label, $2 expected SQLSTATE or OK, $3 SQL (rolled back), $4 how to fix
    printf 'BEGIN;\n%s\nROLLBACK;\n' "$3" | psql -X -q -v ON_ERROR_STOP=1 -v VERBOSITY=sqlstate -d "$DB_S" -f - >"$SCN/p.out" 2>"$SCN/p.err"
    rc=$?
    code=$(grep -m1 -oE 'ERROR:  [0-9A-Z]{5}' "$SCN/p.err" | cut -c9-)
    if [ "$2" = OK ]; then
      if [ "$rc" = 0 ]; then pass "$1"; else fail "$1 was refused: $(plain "$code")" "$4"; fi
    else
      if [ -n "$code" ] && [[ "|$2|" == *"|$code|"* ]]; then pass "$1"
      elif [ "$rc" = 0 ]; then fail "$1 was accepted but must be refused" "$4"
      else fail "$1 was refused for the wrong reason: $(plain "$code"); expected $(plain "${2%%|*}")" "$4"; fi
    fi
  }
  J="INSERT INTO job (id, company_id, title, level, salary_eur, posted_on) OVERRIDING SYSTEM VALUE VALUES"
  probe "a valid company, job (salary NULL), skill link and application are accepted" OK \
    "INSERT INTO company (id, name, city) OVERRIDING SYSTEM VALUE VALUES (900, 'Probe GmbH', 'Bonn'); $J (900, 900, 'Probe job', 'junior', NULL, '2026-12-01'); INSERT INTO job_skill (job_id, skill_id) VALUES (900, 1); INSERT INTO application (id, job_id, applied_on, status) OVERRIDING SYSTEM VALUE VALUES (900, 900, '2026-12-02', 'applied');" \
    "a valid row must be accepted: check that salary_eur may be NULL, that the four status values and three levels are allowed, and that no rule is stricter than the contract"
  probe "a job with an unknown level ('boss') is refused (CHECK)" 23514 "$J (900, 1, 'x', 'boss', 1000, '2026-12-01');" "add CHECK (level IN ('werkstudent', 'intern', 'junior')) to job.level"
  probe "a job with salary 0 is refused (CHECK)" 23514 "$J (900, 1, 'x', 'junior', 0, '2026-12-01');" "add CHECK (salary_eur > 0); NULL stays allowed because a CHECK lets NULL through"
  probe "a job with a negative salary is refused (CHECK)" 23514 "$J (900, 1, 'x', 'junior', -5, '2026-12-01');" "add CHECK (salary_eur > 0)"
  probe "an application with an unknown status ('ghosted') is refused (CHECK)" 23514 "INSERT INTO application (id, job_id, applied_on, status) OVERRIDING SYSTEM VALUE VALUES (900, 1, '2026-12-01', 'ghosted');" "add CHECK (status IN ('applied', 'interview', 'offer', 'rejected')) to application.status"
  probe "a second company with the name 'Bytewerk' is refused (UNIQUE)" 23505 "INSERT INTO company (id, name, city) OVERRIDING SYSTEM VALUE VALUES (900, 'Bytewerk', 'Bonn');" "declare company.name as UNIQUE"
  probe "a second skill with the name 'SQL' is refused (UNIQUE)" 23505 "INSERT INTO skill (id, name) OVERRIDING SYSTEM VALUE VALUES (900, 'SQL');" "declare skill.name as UNIQUE"
  probe "the same skill twice on one job is refused (PRIMARY KEY of job_skill)" 23505 "INSERT INTO job_skill (job_id, skill_id) VALUES (1, 1);" "give job_skill the composite PRIMARY KEY (job_id, skill_id)"
  probe "a job of a company that does not exist is refused (FOREIGN KEY)" 23503 "$J (900, 99, 'x', 'junior', 1000, '2026-12-01');" "declare job.company_id ... REFERENCES company (id)"
  probe "an application for a job that does not exist is refused (FOREIGN KEY)" 23503 "INSERT INTO application (id, job_id, applied_on, status) OVERRIDING SYSTEM VALUE VALUES (900, 99, '2026-12-01', 'applied');" "declare application.job_id ... REFERENCES job (id)"
  probe "a job_skill row for a job that does not exist is refused (FOREIGN KEY)" 23503 "INSERT INTO job_skill (job_id, skill_id) VALUES (99, 1);" "declare job_skill.job_id ... REFERENCES job (id)"
  probe "a job_skill row for a skill that does not exist is refused (FOREIGN KEY)" 23503 "INSERT INTO job_skill (job_id, skill_id) VALUES (1, 99);" "declare job_skill.skill_id ... REFERENCES skill (id)"
  probe "a job without a title is refused (NOT NULL)" 23502 "$J (900, 1, NULL, 'junior', 1000, '2026-12-01');" "declare job.title text NOT NULL"
  probe "a company without a city is refused (NOT NULL)" 23502 "INSERT INTO company (id, name, city) OVERRIDING SYSTEM VALUE VALUES (900, 'No City Ltd', NULL);" "declare company.city text NOT NULL"
  probe "an application without a date is refused (NOT NULL)" 23502 "INSERT INTO application (id, job_id, applied_on, status) OVERRIDING SYSTEM VALUE VALUES (900, 1, NULL, 'applied');" "declare application.applied_on date NOT NULL"
  probe "deleting company 1, which still has jobs, is refused" "23001|23503" "DELETE FROM company WHERE id = 1;" "declare job.company_id ... REFERENCES company (id) ON DELETE RESTRICT"
  rule=$(psql -X -At -d "$DB_S" -c "SELECT string_agg(DISTINCT c.confdeltype::text, '') FROM pg_constraint c WHERE c.contype = 'f' AND c.conrelid = 'job'::regclass AND c.confrelid = 'company'::regclass")
  if [ "$rule" = r ]; then pass "the foreign key job.company_id is declared ON DELETE RESTRICT"
  else fail "the foreign key job.company_id is not declared ON DELETE RESTRICT (found code '${rule:-none}'; r = RESTRICT, a = NO ACTION, c = CASCADE)" "write ON DELETE RESTRICT in the REFERENCES clause so the rule is visible in the schema (NO ACTION also refuses, but the contract asks for RESTRICT)"; fi
  left=$(printf 'BEGIN;\nDELETE FROM job WHERE id = 6;\nSELECT (SELECT count(*) FROM job_skill WHERE job_id = 6) || %s || (SELECT count(*) FROM job WHERE id = 6);\nROLLBACK;\n' "'/'" | psql -X -At -v ON_ERROR_STOP=1 -v VERBOSITY=sqlstate -d "$DB_S" -f - 2>"$SCN/p.err" | grep -E '^[0-9]+/[0-9]+$')
  if [ "$left" = "0/0" ]; then pass "deleting job 6 also deletes its job_skill rows (ON DELETE CASCADE)"
  elif [ -z "$left" ]; then fail "deleting job 6 was refused: $(plain "$(grep -m1 -oE 'ERROR:  [0-9A-Z]{5}' "$SCN/p.err" | cut -c9-)")" "declare job_skill.job_id ... REFERENCES job (id) ON DELETE CASCADE"
  else fail "after deleting job 6, (job_skill rows left)/(job rows left) was $left, expected 0/0" "declare job_skill.job_id ... REFERENCES job (id) ON DELETE CASCADE"; fi
else
  printf 'SKIP  bad-row tests and ON DELETE tests (they need a passing schema.sql and sample rows)\n'
fi

# --- 3. indexes.sql and the plan -------------------------------------------------------------------------------------
if [ "$SCHEMA_OK" != 1 ]; then
  printf 'SKIP  indexes.sql and the plan (they need a passing schema.sql)\n'
elif [ ! -f indexes.sql ]; then
  fail "indexes.sql is missing" "copy the starter files (cp -rn .lab/starter/. .) and write two CREATE INDEX statements in indexes.sql"
elif ! has_code indexes.sql; then
  fail "indexes.sql has no statements yet (only comments)" "write CREATE INDEX statements below the comment lines: one on application (job_id), one on job (company_id, posted_on)"
else
  psql -X -q -v ON_ERROR_STOP=1 -d "$DB_X" -f "$REPO/.lab/seed-data.sql" >/dev/null 2>&1
  if ! psql -X -q -v ON_ERROR_STOP=1 -d "$DB_X" -f indexes.sql >"$SCN/idx.out" 2>"$SCN/idx.err"; then
    msg=$(sqlerr "$SCN/idx.err")
    fail "indexes.sql did not run after schema.sql: ${msg:-see psql}" "run schema.sql in an empty database and then  psql -d mylab -v ON_ERROR_STOP=1 -f indexes.sql ; fix the first error (a table or column name, or an index name that schema.sql already used)"
  else
    idxcols() { # $1 table: leading columns of each index, one per line like "company_id,posted_on"
      psql -X -At -d "$DB_X" -c "SELECT (SELECT string_agg(a.attname, ',' ORDER BY k.ord) FROM unnest(i.indkey::int2[]) WITH ORDINALITY k(attnum, ord) JOIN pg_attribute a ON a.attrelid = i.indrelid AND a.attnum = k.attnum WHERE k.ord <= $2) FROM pg_index i WHERE i.indrelid = '$1'::regclass AND i.indisvalid AND i.indpred IS NULL"
    }
    if idxcols application 1 | grep -qx 'job_id'; then pass "there is an index on application (job_id)"
    else fail "no index starts with application (job_id)" "add  CREATE INDEX application_job_id_idx ON application (job_id);  to indexes.sql"; fi
    if idxcols job 2 | grep -qx 'company_id,posted_on'; then pass "there is an index on job (company_id, posted_on), columns in this order"
    else fail "no index starts with job (company_id, posted_on) in this order" "add  CREATE INDEX job_company_posted_idx ON job (company_id, posted_on);  to indexes.sql (the column order matters)"; fi
    # Bulk rows made by the check itself (not by you): 2000 jobs (ids 1001-3000), 20000 applications (ids 1001-21000).
    if ! psql -X -q -v ON_ERROR_STOP=1 -d "$DB_X" >/dev/null 2>"$SCN/bulk.err" <<'BULK'
INSERT INTO job (id, company_id, title, level, salary_eur, posted_on) OVERRIDING SYSTEM VALUE
  SELECT 1000 + g, 1 + g % 5, 'Bulk job ' || g, 'werkstudent', 1000 + g, DATE '2026-01-01' + (g % 300) FROM generate_series(1, 2000) g;
INSERT INTO application (id, job_id, applied_on, status) OVERRIDING SYSTEM VALUE
  SELECT 1000 + g, 1001 + g % 2000, DATE '2026-01-01' + (g % 300), 'applied' FROM generate_series(1, 20000) g;
ANALYZE;
BULK
    then
      fail "the check could not add its 20000 generated rows to your tables: $(sqlerr "$SCN/bulk.err")" "your schema.sql has a rule that rejects ordinary rows (a CHECK or UNIQUE that is too strict, or an extra required column); fix it so the sample rows and plain job and application rows are accepted"
    else
      plan=$(psql -X -At -d "$DB_X" -c "EXPLAIN SELECT id, applied_on, status FROM application WHERE job_id = 3")
      if printf '%s' "$plan" | grep -q 'Index'; then pass "EXPLAIN of  SELECT ... FROM application WHERE job_id = 3  uses an index (20000 generated rows)"
      else fail "EXPLAIN of  SELECT ... FROM application WHERE job_id = 3  does not use an index on 20000 rows; the plan starts with: $(printf '%s' "$plan" | head -n 1 | cut -c1-100)" "make sure indexes.sql creates an index whose FIRST column is application.job_id; then in psql run  EXPLAIN SELECT id, applied_on, status FROM application WHERE job_id = 3;  and look for Index Scan or Bitmap Index Scan"; fi
    fi
  fi
fi

# --- 4. The five reports ---------------------------------------------------------------------------------------------
# name|reference query (columns and ORDER BY are part of the task; the rows are compared in order)
read_refs() {
cat <<'REFS'
r1|SELECT c.name AS company, count(j.id) AS jobs FROM company c LEFT JOIN job j ON j.company_id = c.id GROUP BY c.id, c.name ORDER BY jobs DESC, company
r2|SELECT company, title, salary_eur FROM (SELECT c.name AS company, j.title, j.salary_eur, row_number() OVER (PARTITION BY c.id ORDER BY j.salary_eur DESC, j.id) AS rn FROM company c JOIN job j ON j.company_id = c.id WHERE j.salary_eur IS NOT NULL) t WHERE rn = 1 ORDER BY salary_eur DESC, company
r3|SELECT month, applications, sum(applications) OVER (ORDER BY month) AS running_total FROM (SELECT to_char(applied_on, 'YYYY-MM') AS month, count(*) AS applications FROM application GROUP BY 1) m ORDER BY month
r4|SELECT j.title FROM job j WHERE EXISTS (SELECT 1 FROM job_skill js JOIN skill s ON s.id = js.skill_id WHERE js.job_id = j.id AND s.name = 'SQL') AND EXISTS (SELECT 1 FROM job_skill js JOIN skill s ON s.id = js.skill_id WHERE js.job_id = j.id AND s.name = 'Python') ORDER BY j.title
r5|SELECT id, applied_on, applied_on - lag(applied_on) OVER (ORDER BY applied_on, id) AS days_since_previous FROM application ORDER BY applied_on, id
REFS
}
ORDERBY_FIX="end the query with ORDER BY as the task says (the check compares the rows in that order)"
if [ "$SCHEMA_OK" != 1 ]; then
  printf 'SKIP  the five reports (they need a passing schema.sql and sample rows)\n'
elif ! psql -X -q -v ON_ERROR_STOP=1 -d "$DB_V" -f "$REPO/.lab/seed-data-variant.sql" >/dev/null 2>"$SCN/err"; then
  fail "the second data set (.lab/seed-data-variant.sql) was refused by your schema: $(sqlerr "$SCN/err")" "a rule in your schema.sql is stricter than the contract allows (for example UNIQUE on a column that may repeat, or a CHECK that rejects a valid level); fix schema.sql"
else
  run_report() { # $1 file, $2 db, $3 out; read-only transaction mode, 10 s limit
    PGOPTIONS='-c default_transaction_read_only=on -c statement_timeout=10000' \
      psql -X -q --csv -v ON_ERROR_STOP=1 -d "$2" -f "$1" >"$3" 2>"$3.err" </dev/null
  }
  while IFS='|' read -r id ref; do
    f="reports/$id.sql"
    if [ ! -f "$f" ]; then fail "$f is missing" "copy the starter files (cp -rn .lab/starter/. .) and write your query in $f"; continue; fi
    if ! has_code "$f"; then fail "$f has no query yet (only comments)" "write one SELECT statement below the comment lines, ending with a semicolon"; continue; fi
    if ! grep -v '^[[:space:]]*--' "$f" | grep -qi 'order[[:space:]]\{1,\}by'; then fail "$f has no ORDER BY" "$ORDERBY_FIX"; continue; fi
    bad=""
    for pair in "sample:$DB_S" "second:$DB_V"; do
      setname=${pair%%:*}; db=${pair#*:}
      if ! run_report "$f" "$db" "$SCN/$id.$setname.got"; then
        msg=$(grep -m1 -E 'ERROR|FATAL' "$SCN/$id.$setname.got.err" | cut -c1-160)
        bad="did not run: ${msg:-see the message from psql}"; fixmsg="run it yourself:  psql -d mylab -f $f  after loading schema.sql and .lab/seed-data.sql; fix the first error message; the file must be one SELECT only"; break
      fi
      psql -X -q --csv -v ON_ERROR_STOP=1 -d "$db" -c "$ref" >"$SCN/$id.$setname.want" 2>/dev/null </dev/null
      gh=$(head -n 1 "$SCN/$id.$setname.got" | tr 'A-Z' 'a-z'); wh=$(head -n 1 "$SCN/$id.$setname.want" | tr 'A-Z' 'a-z')
      if [ "$gh" != "$wh" ]; then bad="returns the columns \"${gh:-none}\" but the task asks for \"$wh\""; fixmsg="use exactly the columns named in the task, in that order (rename with AS)"; break; fi
      if ! cmp -s "$SCN/$id.$setname.got" "$SCN/$id.$setname.want"; then
        ng=$(($(wc -l <"$SCN/$id.$setname.got") - 1)); nw=$(($(wc -l <"$SCN/$id.$setname.want") - 1))
        if cmp -s <(sort "$SCN/$id.$setname.got") <(sort "$SCN/$id.$setname.want"); then
          bad="has the right rows on the $setname data but in the wrong order"; fixmsg="$ORDERBY_FIX"
        else
          if [ "$ng" = "$nw" ]; then cnt="returns the right number of rows ($ng) but some values differ"; else cnt="returns $ng row(s) but the expected result has $nw"; fi
          if [ "$setname" = second ]; then bad="is right on the sample rows but wrong on a second data set the check built: it $cnt"; fixmsg="your query probably depends on the sample data (a fixed id, name or month) instead of the rule; the second data set has other ids, a company without jobs, a salary tie, two applications on one day and a month without applications. Re-read the task in .lab/README.md"
          else bad="$cnt on the sample rows"; fixmsg="read the task in .lab/README.md again; run your query by hand and compare with the expected rows; a missing or extra row usually means a wrong JOIN type, a wrong filter, NULL handling or the window definition"; fi
        fi
        break
      fi
    done
    if [ -z "$bad" ]; then pass "$f returns the expected rows, in the asked order, on the sample rows and on a second data set"
    else fail "$f $bad" "$fixmsg"; fi
  done < <(read_refs)
fi

# --- 5. explain.md ---------------------------------------------------------------------------------------------------
if [ ! -f explain.md ]; then
  fail "explain.md is missing" "copy the starter files (cp -rn .lab/starter/. .) and fill in the three sections"
elif cmp -s explain.md .lab/starter/explain.md; then
  fail "explain.md is still the starter text" "run EXPLAIN on your own database before and after the index and write what you saw under each heading"
else
  body() { # text under a heading up to the next heading, comments and the placeholder removed
    awk -v h="$1" '$0 == h {on=1; next} /^## /{on=0} on' explain.md | grep -v '^[[:space:]]*<!--' | grep -v '(write here)'
  }
  words() { printf '%s' "$1" | wc -w | tr -d ' '; }
  e_ok=1
  for spec in "## Plan without the index|plan" "## Plan with the index|plan" "## What changed and why|text"; do
    h=${spec%%|*}; kind=${spec##*|}
    if ! grep -qx "$h" explain.md; then fail "explain.md has no heading \"$h\"" "keep the three headings of the starter exactly: ## Plan without the index, ## Plan with the index, ## What changed and why"; e_ok=0; continue; fi
    b=$(body "$h"); n=$(words "$b")
    if [ "$kind" = plan ]; then
      if ! printf '%s' "$b" | grep -q 'Scan'; then fail "explain.md under \"$h\": no pasted plan (no line with Scan in it)" "paste the output of EXPLAIN (a line like Seq Scan on application ...) and add one or two sentences about it"; e_ok=0
      elif [ "$n" -lt 12 ]; then fail "explain.md under \"$h\" has only $n words" "paste the plan and add a sentence on what the plan does"; e_ok=0; fi
    elif [ "$n" -lt 25 ]; then fail "explain.md under \"$h\" has only $n words (at least 25 are asked)" "explain in your own words why the plan changed, and when an index would not help"; e_ok=0; fi
  done
  [ "$e_ok" = 1 ] && pass "explain.md has the three sections, two pasted plans and an explanation (its quality is not judged)"
fi

# --- Summary ------------------------------------------------------------------------------------------------------
cat <<'NOTE'

What this check did NOT look at:
  - whether you understand your schema and queries or wrote them yourself (an AI tool or a copy passes the same way);
  - whether your design is good: names of constraints and indexes, normal forms, extra columns are not looked at beyond the contract (extra tables and columns are refused);
  - whether explain.md is true or well explained: only its structure, a pasted plan and a minimum length are checked;
  - how fast the reports are, or other correct reports that return different columns;
  - that the index makes the query fast: the check only looks that the plan contains an index node, on rows it generated itself (2000 jobs, 20000 applications) in a scratch database; it prints no timings;
  - rules not in the contract (what happens when an application's job is deleted, whether an application can repeat), transactions, views, and your use of psql;
  - a report that fits both data sets by luck, or one written for the two known data sets (both are public files in the repository, so a query keyed to their ids or names passes), and your local PostgreSQL set-up (the official result is the run on GitHub, with PostgreSQL 19.0).
NOTE
if [ "$FAILS" -gt 0 ]; then
  printf '\n%s requirement(s) failed. Fix the FAIL lines above (each says how), commit, and run again.\n' "$FAILS"
  exit 1
fi
printf '\nAll requirements passed.\n'
