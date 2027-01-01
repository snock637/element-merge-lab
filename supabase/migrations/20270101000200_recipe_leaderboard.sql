create table if not exists public.recipe_contributions (
  id bigint generated always as identity primary key,
  notebook_owner uuid not null references auth.users(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  recipe_key text not null,
  created_at timestamptz not null default now(),
  unique (notebook_owner, user_id, recipe_key)
);

alter table public.recipe_contributions enable row level security;

grant insert on public.recipe_contributions to authenticated;

drop policy if exists "Users can record their own recipe contributions" on public.recipe_contributions;
create policy "Users can record their own recipe contributions"
  on public.recipe_contributions for insert
  to authenticated
  with check (
    auth.uid() = user_id
    and (
      notebook_owner = auth.uid()
      or exists (
        select 1 from public.notebook_members nm
        where nm.notebook_owner = recipe_contributions.notebook_owner
          and nm.member_id = auth.uid()
      )
    )
  );

create index if not exists recipe_contributions_leaderboard_idx
  on public.recipe_contributions (notebook_owner, user_id);

create or replace function public.get_recipe_leaderboard(p_notebook_owner uuid)
returns table (user_id uuid, username text, recipe_count bigint)
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  if auth.uid() <> p_notebook_owner and not exists (
    select 1 from public.notebook_members nm
    where nm.notebook_owner = p_notebook_owner
      and nm.member_id = auth.uid()
  ) then
    raise exception 'You do not have access to this notebook';
  end if;

  return query
  select
    rc.user_id,
    coalesce(nullif(rl.username, ''), 'User ' || left(rc.user_id::text, 8)) as username,
    count(*)::bigint as recipe_count
  from public.recipe_contributions rc
  left join public.roblox_links rl on rl.user_id = rc.user_id
  where rc.notebook_owner = p_notebook_owner
  group by rc.user_id, rl.username
  order by count(*) desc, coalesce(nullif(rl.username, ''), rc.user_id::text) asc;
end;
$$;

revoke all on function public.get_recipe_leaderboard(uuid) from public;
grant execute on function public.get_recipe_leaderboard(uuid) to authenticated;
