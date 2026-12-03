-- Series dates: the run of days the site is for (first and last day, UK dates).
-- Before the start, visitors see a "starting on…" note; after the end, a "finished" note.
-- The admin's Schedule shows every day of the series. Both empty = no series (rolling 14 days).

alter table public.settings
  add column series_start date,
  add column series_end date,
  add constraint settings_series_order
    check (series_start is null or series_end is null or series_end >= series_start);

grant update (series_start, series_end) on public.settings to authenticated;

-- The first series: Friday 11 December 2026 to Thursday 7 January 2027.
update public.settings set series_start = date '2026-12-11', series_end = date '2027-01-07' where id = 1;
