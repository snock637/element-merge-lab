-- Community stars for pending public notebook submissions.
-- Each authenticated account can star a pending merge once and toggle it off.

create table if not exists public.notebook_suggestion_stars (
  suggestion_id text not null,
  notebook_owner uuid not null references auth.users(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (suggestion_id, user_id)
);

create index if not exists notebook_suggestion_stars_notebook_idx
  on public.notebook_suggestion_stars (notebook_owner, suggestion_id);

alter table public.notebook_suggestion_stars enable row level security;
revoke all on public.notebook_suggestion_stars from anon, authenticated;

-- Public submitters can see pending entries in the one published community notebook.
create or replace function public.get_public_notebook_suggestions()
returns table (
  id text,
  ingredient_a text,
  ingredient_b text,
  proposed_result text,
  status text
)
language sql
security definer
set search_path = public
stable
as $$
  select
    s.id::text,
    s.ingredient_a,
    s.ingredient_b,
    s.proposed_result,
    s.status
  from public.public_notebook_settings p
  join public.notebook_suggestions s on s.notebook_id = p.notebook_owner
  where p.singleton = true
    and s.status = 'experiment'
  order by s.id desc;
$$;

-- Return only aggregate counts and whether the current user starred each entry.
create or replace function public.get_public_notebook_suggestion_stars()
returns table (
  suggestion_id text,
  star_count bigint,
  starred_by_me boolean
)
language plpgsql
security definer
set search_path = public
stable
as $$
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  return query
  select
    s.id::text,
    count(st.user_id)::bigint,
    coalesce(bool_or(st.user_id = auth.uid()), false)
  from public.public_notebook_settings p
  join public.notebook_suggestions s on s.notebook_id = p.notebook_owner
  left join public.notebook_suggestion_stars st
    on st.suggestion_id = s.id::text
   and st.notebook_owner = p.notebook_owner
  where p.singleton = true
    and s.status = 'experiment'
  group by s.id
  order by s.id desc;
end;
$$;

-- Lock the pending suggestion while toggling to make rapid double taps deterministic.
create or replace function public.toggle_public_notebook_suggestion_star(
  p_suggestion_id text
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_notebook_owner uuid;
  v_status text;
  v_public_owner uuid;
  v_deleted integer;
begin
  if auth.uid() is null then
    raise exception 'Sign in to star a merge';
  end if;

  select notebook_id, status
    into v_notebook_owner, v_status
  from public.notebook_suggestions
  where id::text = p_suggestion_id
  for update;

  if not found or v_status <> 'experiment' then
    raise exception 'This merge is no longer pending';
  end if;

  select notebook_owner
    into v_public_owner
  from public.public_notebook_settings
  where singleton = true;

  if v_public_owner is null or v_public_owner <> v_notebook_owner then
    raise exception 'This merge is not part of the public notebook';
  end if;

  delete from public.notebook_suggestion_stars
  where suggestion_id = p_suggestion_id
    and notebook_owner = v_notebook_owner
    and user_id = auth.uid();

  get diagnostics v_deleted = row_count;
  if v_deleted > 0 then
    return false;
  end if;

  insert into public.notebook_suggestion_stars (
    suggestion_id, notebook_owner, user_id
  ) values (
    p_suggestion_id, v_notebook_owner, auth.uid()
  )
  on conflict (suggestion_id, user_id) do nothing;

  return true;
end;
$$;

-- Remove stale stars when a suggestion is verified, rejected, or deleted.
create or replace function public.cleanup_notebook_suggestion_stars()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'DELETE' then
    delete from public.notebook_suggestion_stars
    where suggestion_id = old.id::text;
    return old;
  end if;

  if new.status <> 'experiment' then
    delete from public.notebook_suggestion_stars
    where suggestion_id = new.id::text;
  end if;
  return new;
end;
$$;

drop trigger if exists notebook_suggestion_stars_cleanup on public.notebook_suggestions;
create trigger notebook_suggestion_stars_cleanup
after update of status or delete on public.notebook_suggestions
for each row execute function public.cleanup_notebook_suggestion_stars();

revoke all on function public.get_public_notebook_suggestions() from public;
revoke all on function public.get_public_notebook_suggestion_stars() from public;
revoke all on function public.toggle_public_notebook_suggestion_star(text) from public;
grant execute on function public.get_public_notebook_suggestions() to authenticated;
grant execute on function public.get_public_notebook_suggestion_stars() to authenticated;
grant execute on function public.toggle_public_notebook_suggestion_star(text) to authenticated;
