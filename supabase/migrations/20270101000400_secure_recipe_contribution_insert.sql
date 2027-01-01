-- Record unique recipe contributions through a security-definer function.
-- The caller can only record contributions for their own account and a notebook they belong to.
create or replace function public.record_recipe_contributions(
  p_notebook_owner uuid,
  p_recipe_keys text[]
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  if auth.uid() <> p_notebook_owner and not exists (
    select 1
    from public.notebook_members nm
    where nm.notebook_owner = p_notebook_owner
      and nm.member_id = auth.uid()
  ) then
    raise exception 'You do not have access to this notebook';
  end if;

  insert into public.recipe_contributions (notebook_owner, user_id, recipe_key)
  select p_notebook_owner, auth.uid(), k
  from unnest(coalesce(p_recipe_keys, array[]::text[])) as k
  where k is not null and k <> ''
  on conflict (notebook_owner, user_id, recipe_key) do nothing;
end;
$$;

revoke all on function public.record_recipe_contributions(uuid, text[]) from public;
grant execute on function public.record_recipe_contributions(uuid, text[]) to authenticated;
