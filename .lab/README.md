# SQL lab kit (SQL and relational databases, Intermediate)

Files in this kit (copy them unchanged; the app checks they match the published version):

- `.github/workflows/lab-check.yml`: runs the check on GitHub (an Ubuntu machine with a PostgreSQL 19.0 service container) after every push, and on demand.
- `.lab/check.sh`: the check. It creates scratch databases, runs your files and prints one `PASS` or `FAIL` line per requirement, each `FAIL` with "How to fix".
- `.lab/seed-data.sql`: the sample rows (INSERT statements only, no tables): 5 companies, 10 jobs, 6 skills, 23 job-skill links, 9 applications. Load them into a database of your own after your `schema.sql` to try queries by hand:
  `createdb mylab && psql -d mylab -v ON_ERROR_STOP=1 -f schema.sql -f .lab/seed-data.sql`
- `.lab/seed-data-variant.sql`: a second, different data set that the check also runs your reports on (see below).
- `.lab/starter/`: your starting files. Copy them into the repository root without overwriting anything:
  `cp -rn .lab/starter/. .`

You write these files (they are not part of the kit): `schema.sql`, `indexes.sql`, `reports/r1.sql` to `reports/r5.sql`, `explain.md`.

What the check proves: your `schema.sql` creates the five tables with the asked columns and PostgreSQL refuses the bad rows listed below; deleting a company that still has jobs is refused and deleting a job removes its skill links; `indexes.sql` creates the two indexes and the plan for a search by `job_id` uses an index; each report returns the expected rows in the asked order on the sample rows **and** on a second data set; `explain.md` has its three sections.
What it cannot prove: see the end of the check output and the list at the bottom of this file. Run it yourself with `bash .lab/check.sh` (it needs a local PostgreSQL; the run on GitHub is the official result).

## schema.sql

The check runs `schema.sql` in an empty database. It must create exactly these five tables (no others, no extra columns). The order of the columns does not matter; the names, types and `NOT NULL` do. Ids are plain `integer` primary keys: the sample rows bring their own ids (an identity column is fine too).

| Table | Column | Type | Rules |
|---|---|---|---|
| `company` | `id` | `integer` | primary key |
| | `name` | `text` | required, unique |
| | `city` | `text` | required |
| `job` | `id` | `integer` | primary key |
| | `company_id` | `integer` | required, must exist in `company`; `ON DELETE RESTRICT` |
| | `title` | `text` | required |
| | `level` | `text` | required, one of `werkstudent`, `intern`, `junior` |
| | `salary_eur` | `integer` | may be NULL; if given, greater than 0 |
| | `posted_on` | `date` | required |
| `skill` | `id` | `integer` | primary key |
| | `name` | `text` | required, unique |
| `job_skill` | `job_id` | `integer` | required, must exist in `job`; `ON DELETE CASCADE` |
| | `skill_id` | `integer` | required, must exist in `skill` |
| | | | primary key (`job_id`, `skill_id`) together |
| `application` | `id` | `integer` | primary key |
| | `job_id` | `integer` | required, must exist in `job` |
| | `applied_on` | `date` | required |
| | `status` | `text` | required, one of `applied`, `interview`, `offer`, `rejected` |

Write only `CREATE TABLE` statements (no INSERTs). The check then loads `seed-data.sql` into your tables and tries these rows in a transaction that it rolls back:

- accepted: a valid company, a job with `salary_eur` NULL, a job-skill link and an application;
- refused by `CHECK` (SQLSTATE 23514): level `boss`, salary 0, salary -5, application status `ghosted`;
- refused by `UNIQUE` or the primary key (23505): a second company named `Bytewerk`, a second skill named `SQL`, the same skill twice on one job;
- refused by `FOREIGN KEY` (23503): a job of company 99, an application for job 99, a job-skill link to job 99 or skill 99;
- refused by `NOT NULL` (23502): a job without title, a company without city, an application without date;
- deleting company 1 (it has jobs) is refused (23503), and `job.company_id` is declared `ON DELETE RESTRICT`;
- deleting job 6 leaves no `job_skill` row of job 6 (`ON DELETE CASCADE`).

Not part of the contract, so not checked: what happens when you delete a job that has applications, and whether the same application may be entered twice.

## indexes.sql

Run after `schema.sql`. It must create (names are yours): one index whose first column is `application (job_id)` and one whose first two columns are `job (company_id, posted_on)` in this order. Then the check adds **its own** generated rows to a scratch database (2000 jobs with ids 1001 to 3000 and 20000 applications with ids 1001 to 21000, spread over those jobs; nothing of this is written to your repository), runs `ANALYZE` and asks PostgreSQL for the plan of
`SELECT id, applied_on, status FROM application WHERE job_id = 3`. The plan must contain the word `Index` (an `Index Scan`, a `Bitmap Index Scan` or an `Index Only Scan`). Without your index it is a `Seq Scan`.

## reports/r1.sql to r5.sql

One `SELECT` statement per file (a `WITH ... SELECT` is fine), ending with a semicolon. Comment lines start with `--`. The check runs each file read-only. Use exactly the column names given. **Every report needs an `ORDER BY` as given: the rows are compared in that order.** Each report is run twice: on the sample rows, and on a second data set (`.lab/seed-data-variant.sql`) with other ids, other skill ids, a company without jobs, a company whose jobs have no salary, a salary tie, two applications on one day, a month without applications and a change of year. A query that only fits the sample rows (a fixed id or name) fails on the second set.

| File | Columns | Task | Order |
|---|---|---|---|
| `reports/r1.sql` | `company`, `jobs` | Every company (its name) with its number of jobs, companies with 0 jobs included. | `jobs` high to low, then `company` A to Z |
| `reports/r2.sql` | `company`, `title`, `salary_eur` | For each company the best-paid job that has a salary (jobs with NULL salary are ignored; on a tie the job with the lower `id`). A company without such a job does not appear. | `salary_eur` high to low, then `company` A to Z |
| `reports/r3.sql` | `month`, `applications`, `running_total` | Applications per month, `month` as text `YYYY-MM` (`to_char`), and the running total of all applications up to and including that month. Months with no application do not appear. | `month` old to new |
| `reports/r4.sql` | `title` | The titles of jobs that ask for both the skill named `SQL` and the skill named `Python` (look the skills up by name). | `title` A to Z |
| `reports/r5.sql` | `id`, `applied_on`, `days_since_previous` | Every application with the number of days since the application before it, where "before" means sorted by `applied_on`, then `id`. The first one has NULL. | `applied_on`, then `id` |

For comparison the check turns each result into plain text (CSV), so `4` and `4.0` differ; whole numbers are expected. Katas and sections practise the same ideas on other questions; the five tasks here are yours to solve.

## explain.md

Keep the three headings of the starter exactly: `## Plan without the index`, `## Plan with the index`, `## What changed and why`. Under the first two, paste the output of `EXPLAIN SELECT id, applied_on, status FROM application WHERE job_id = 3;` from your own database (a line with `Scan` in it) plus a sentence; at least 12 words each. Under the third, at least 25 words in your own words: why the plan changed, and when an index would not help. The file must differ from the starter. The check does not judge whether it is true.

## What the check does not look at

- whether you understand your SQL or wrote it yourself, and whether an AI wrote it;
- your design choices beyond the contract (constraint and index names, normal forms);
- whether `explain.md` is correct, and real speed: no timings are taken or claimed;
- rules that are not listed above, transactions and views (a helper view is allowed; only tables are compared with the contract);
- a report written only for the two known data sets: both are public files in this repository, so a query keyed to their ids or names would pass;
- your local PostgreSQL set-up; the official result is the run on GitHub (PostgreSQL 19.0).
