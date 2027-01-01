-- Public submissions: any authenticated Element Merge Lab user may submit
-- to the owner's published shared notebook. Only owner/moderators can verify.
create table if not exists public.public_notebook_settings (
  singleton boolean primary key default true check (singleton),
  notebook_owner uuid not null references auth.users(id) on delete cascade,
  updated_at timestamptz not null default now()
);

alter table public.public_notebook_settings enable row level security;
revoke all on public.public_notebook_settings from anon, authenticated;

create or replace function public.register_public_notebook_for_submissions()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  if not exists (select 1 from public.recipe_notebooks where user_id = auth.uid()) then
    raise exception 'Create your shared notebook before enabling public submissions';
  end if;
  insert into public.public_notebook_settings(singleton, notebook_owner)
  values (true, auth.uid())
  on conflict (singleton) do update
    set notebook_owner = excluded.notebook_owner, updated_at = now();
end;
$$;

create or replace function public.get_public_notebook_owner()
returns uuid
language sql
security definer
set search_path = public
stable
as $$
  select notebook_owner from public.public_notebook_settings where singleton = true;
$$;

create or replace function public.submit_public_notebook_suggestion(
  p_ingredient_a text,
  p_ingredient_b text,
  p_proposed_result text
)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_owner uuid;
  v_id text;
  v_key text;
begin
  if auth.uid() is null then raise exception 'Sign in to submit a merge'; end if;
  if coalesce(length(p_ingredient_a),0)=0 or coalesce(length(p_ingredient_b),0)=0 or coalesce(length(p_proposed_result),0)=0 then
    raise exception 'All three merge fields are required';
  end if;
  if length(p_ingredient_a)>50 or length(p_ingredient_b)>50 or length(p_proposed_result)>50 then
    raise exception 'Merge values cannot exceed 50 characters';
  end if;

  select notebook_owner into v_owner
  from public.public_notebook_settings where singleton = true;
  if v_owner is null then raise exception 'Public submissions are not enabled yet'; end if;
  if auth.uid() = v_owner then raise exception 'The notebook owner should add owner recipes directly'; end if;

  insert into public.notebook_suggestions(notebook_id,user_id,ingredient_a,ingredient_b,proposed_result,status)
  values(v_owner,auth.uid(),p_ingredient_a,p_ingredient_b,p_proposed_result,'experiment')
  returning id::text into v_id;

  if p_ingredient_a < p_ingredient_b then
    v_key := json_build_array(json_build_array(p_ingredient_a,p_ingredient_b))::text;
  else
    v_key := json_build_array(json_build_array(p_ingredient_b,p_ingredient_a))::text;
  end if;

  insert into public.recipe_contributions(notebook_owner,user_id,recipe_key)
  values(v_owner,auth.uid(),v_key)
  on conflict(notebook_owner,user_id,recipe_key) do nothing;

  return v_id;
end;
$$;

revoke all on function public.register_public_notebook_for_submissions() from public;
revoke all on function public.get_public_notebook_owner() from public;
revoke all on function public.submit_public_notebook_suggestion(text,text,text) from public;
grant execute on function public.register_public_notebook_for_submissions() to authenticated;
grant execute on function public.get_public_notebook_owner() to authenticated;
grant execute on function public.submit_public_notebook_suggestion(text,text,text) to authenticated;
