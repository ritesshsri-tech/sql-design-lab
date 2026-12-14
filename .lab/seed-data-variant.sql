-- A second, different data set. The check loads it into a separate scratch database (your schema.sql first) and runs
-- your five reports there too, so a report that only fits the sample rows (fixed ids, fixed names) fails.
-- Different ids, different skill ids, a company with no jobs, a company whose jobs have no salary, a salary tie,
-- two applications on the same day, a month without applications and a year change.
INSERT INTO company (id, name, city) OVERRIDING SYSTEM VALUE VALUES
  (10, 'Alpha Soft', 'Berlin'), (11, 'Beta Cloud', 'Kassel'), (12, 'Gamma Works', 'Hamburg'),
  (13, 'Delta Data', 'Berlin'), (14, 'Epsilon', 'Bonn');
INSERT INTO job (id, company_id, title, level, salary_eur, posted_on) OVERRIDING SYSTEM VALUE VALUES
  (20, 10, 'Alpha Backend', 'junior', 4000, '2027-01-05'),
  (21, 10, 'Alpha Ops', 'intern', 4000, '2027-01-09'),
  (22, 11, 'Beta Cloud Work', 'werkstudent', 2500, '2027-02-01'),
  (23, 12, 'Gamma One', 'intern', NULL, '2027-02-02'),
  (24, 12, 'Gamma Two', 'werkstudent', NULL, '2027-02-03'),
  (25, 13, 'Delta Analyst', 'junior', 3800, '2027-03-01'),
  (26, 13, 'Delta Pipeline', 'junior', 4600, '2027-03-07'),
  (27, 13, 'Delta Intern', 'intern', 1700, '2027-03-09');
INSERT INTO skill (id, name) OVERRIDING SYSTEM VALUE VALUES
  (1, 'Git'), (2, 'Python'), (3, 'SQL'), (4, 'Docker'), (5, 'Azure');
INSERT INTO job_skill (job_id, skill_id) VALUES
  (20, 2), (20, 3), (21, 1), (22, 5), (22, 2), (23, 3), (24, 2), (25, 3), (25, 2), (26, 2), (26, 3), (26, 4), (27, 3);
INSERT INTO application (id, job_id, applied_on, status) OVERRIDING SYSTEM VALUE VALUES
  (30, 20, '2026-12-30', 'applied'), (31, 21, '2026-12-30', 'rejected'), (32, 22, '2027-01-15', 'interview'),
  (33, 25, '2027-03-02', 'applied'), (34, 26, '2027-03-02', 'offer'), (35, 20, '2027-03-20', 'rejected');
