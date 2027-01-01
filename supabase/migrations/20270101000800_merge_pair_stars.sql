-- Stars attach to a pending merge pair, regardless of whether it was
-- submitted through the public form or entered by the notebook owner.
create table if not exists public.notebook_merge_stars (
  id bigint generated always as identity primary key,
  notebook_owner uuid not null references auth.users(id) on delete cascade,
  ingredient_low text not null,
  ingredient_high text not null,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (notebook_owner, ingredient_low, ingredient_high, user_id),
  check (ingredient_low <= ingredient_high)
);

create index if not exists notebook_merge_stars_lookup_idx
  on public.notebook_merge_stars (notebook_owner, ingredient_low, ingredient_high);

alter table public.notebook_merge_stars enable row level security;
revoke all on public.notebook_merge_stars from anon, authenticated;

-- Preserve any stars recorded by the earlier suggestion-only migration, if installed.
do $
begin
  if to_regclass('public.notebook_suggestion_stars') is not null then
    execute $migration$
      insert into public.notebook_merge_stars(notebook_owner, ingredient_low, ingredient_high, user_id)
      select distinct
        s.notebook_owner,
        least(s.ingredient_a, s.ingredient_b),
        greatest(s.ingredient_a, s.ingredient_b),
        s.user_id
      from public.notebook_suggestion_stars old_star
      join public.notebook_suggestions s
        on s.id::text = old_star.suggestion_id
      where s.status = 'experiment'
      on conflict (notebook_owner, ingredient_low, ingredient_high, user_id) do nothing
    $migration$;
  end if;
end;
$;

create or replace function public.get_public_notebook_merge_stars()
returns table (
  ingredient_a text,
  ingredient_b text,
  star_count bigint,
  starred_by_me boolean
)
language plpgsql
security definer
set search_path = public
stable
as $$
declare
  v_owner uuid;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select notebook_owner into v_owner
  from public.public_notebook_settings
  where singleton = true;

  if v_owner is null then
    return;
  end if;

  return query
  select
    stars.ingredient_low,
    stars.ingredient_high,
    count(*)::bigint,
    coalesce(bool_or(stars.user_id = auth.uid()), false)
  from public.notebook_merge_stars stars
  where stars.notebook_owner = v_owner
    and (
      exists (
        select 1
        from public.notebook_suggestions suggestions
        where suggestions.notebook_id = v_owner
          and suggestions.status = 'experiment'
          and least(suggestions.ingredient_a, suggestions.ingredient_b) = stars.ingredient_low
          and greatest(suggestions.ingredient_a, suggestions.ingredient_b) = stars.ingredient_high
      )
      or exists (
        select 1
        from public.recipe_notebooks notebooks
        cross join lateral jsonb_array_elements(coalesce(notebooks.notebook->'unverified', '[]'::jsonb)) pending
        where notebooks.user_id = v_owner
          and least(pending->>'a', pending->>'b') = stars.ingredient_low
          and greatest(pending->>'a', pending->>'b') = stars.ingredient_high
      )
    )
  group by stars.ingredient_low, stars.ingredient_high
  order by count(*) desc, stars.ingredient_low, stars.ingredient_high;
end;
$$;

create or replace function public.toggle_public_notebook_merge_star(
  p_ingredient_a text,
  p_ingredient_b text
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner uuid;
  v_low text;
  v_high text;
  v_deleted integer;
  v_is_pending boolean;
begin
  if auth.uid() is null then
    raise exception 'Sign in to star a merge';
  end if;
  if coalesce(p_ingredient_a, '') = '' or coalesce(p_ingredient_b, '') = '' then
    raise exception 'Both ingredients are required';
  end if;

  select notebook_owner into v_owner
  from public.public_notebook_settings
  where singleton = true;
  if v_owner is null then
    raise exception 'Public submissions are not enabled';
  end if;

  v_low := least(p_ingredient_a, p_ingredient_b);
  v_high := greatest(p_ingredient_a, p_ingredient_b);

  select exists (
    select 1
    from public.notebook_suggestions suggestions
    where suggestions.notebook_id = v_owner
      and suggestions.status = 'experiment'
      and least(suggestions.ingredient_a, suggestions.ingredient_b) = v_low
      and greatest(suggestions.ingredient_a, suggestions.ingredient_b) = v_high
  ) or exists (
    select 1
    from public.recipe_notebooks notebooks
    cross join lateral jsonb_array_elements(coalesce(notebooks.notebook->'unverified', '[]'::jsonb)) pending
    where notebooks.user_id = v_owner
      and least(pending->>'a', pending->>'b') = v_low
      and greatest(pending->>'a', pending->>'b') = v_high
  ) into v_is_pending;

  if not v_is_pending then
    raise exception 'This merge is no longer pending';
  end if;

  delete from public.notebook_merge_stars
  where notebook_owner = v_owner
    and ingredient_low = v_low
    and ingredient_high = v_high
    and user_id = auth.uid();

  get diagnostics v_deleted = row_count;
  if v_deleted > 0 then
    return false;
  end if;

  insert into public.notebook_merge_stars(notebook_owner, ingredient_low, ingredient_high, user_id)
  values(v_owner, v_low, v_high, auth.uid())
  on conflict(notebook_owner, ingredient_low, ingredient_high, user_id) do nothing;

  return true;
end;
$$;

revoke all on function public.get_public_notebook_merge_stars() from public;
revoke all on function public.toggle_public_notebook_merge_star(text, text) from public;
grant execute on function public.get_public_notebook_merge_stars() to authenticated;
grant execute on function public.toggle_public_notebook_merge_star(text, text) to authenticated;
