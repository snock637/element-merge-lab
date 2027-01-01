-- Owner-managed notebook roles and moderator verification.
-- Existing suggestor rows remain unchanged. Moderators can approve suggestions only.

do $$
declare
  constraint_row record;
begin
  for constraint_row in
    select conname
    from pg_constraint
    where conrelid = 'public.notebook_members'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%role%'
  loop
    execute format('alter table public.notebook_members drop constraint %I', constraint_row.conname);
  end loop;
end;
$$;

alter table public.notebook_members
  add constraint notebook_members_role_check
  check (role in ('suggestor', 'moderator', 'member'));

create or replace function public.set_notebook_member_role(
  p_member_id uuid,
  p_role text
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

  if p_role not in ('suggestor', 'moderator') then
    raise exception 'Role must be suggestor or moderator';
  end if;

  update public.notebook_members
  set role = p_role
  where notebook_owner = auth.uid()
    and member_id = p_member_id;

  if not found then
    raise exception 'User is not a member of your notebook';
  end if;
end;
$$;

create or replace function public.approve_notebook_suggestion_by_reviewer(
  p_suggestion_id text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_suggestion record;
  v_notebook jsonb;
  v_recipes jsonb;
  v_next_id bigint;
  v_exists boolean;
  v_recipe_key text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select id, notebook_id, user_id, ingredient_a, ingredient_b, proposed_result, status
    into v_suggestion
  from public.notebook_suggestions
  where id::text = p_suggestion_id
  for update;

  if not found then
    raise exception 'Submission not found';
  end if;

  if auth.uid() <> v_suggestion.notebook_id and not exists (
    select 1
    from public.notebook_members nm
    where nm.notebook_owner = v_suggestion.notebook_id
      and nm.member_id = auth.uid()
      and nm.role = 'moderator'
  ) then
    raise exception 'Only the notebook owner or a moderator can verify submissions';
  end if;

  if v_suggestion.status not in ('experiment', 'approved') then
    raise exception 'This submission is no longer pending';
  end if;

  select notebook
    into v_notebook
  from public.recipe_notebooks
  where user_id = v_suggestion.notebook_id
  for update;

  if not found then
    raise exception 'Shared notebook not found';
  end if;

  v_recipes := coalesce(v_notebook->'recipes', '[]'::jsonb);
  if jsonb_typeof(v_recipes) <> 'array' then
    raise exception 'Notebook recipe data is invalid';
  end if;

  select exists (
    select 1
    from jsonb_array_elements(v_recipes) as recipe
    where recipe->>'status' = 'confirmed'
      and (
        (recipe->>'a' = v_suggestion.ingredient_a and recipe->>'b' = v_suggestion.ingredient_b)
        or
        (recipe->>'a' = v_suggestion.ingredient_b and recipe->>'b' = v_suggestion.ingredient_a)
      )
  ) into v_exists;

  if not v_exists then
    v_next_id := greatest(coalesce(nullif(v_notebook->>'nextId', '')::bigint, 1), 1);
    v_recipes := v_recipes || jsonb_build_array(jsonb_build_object(
      'id', v_next_id,
      'a', v_suggestion.ingredient_a,
      'b', v_suggestion.ingredient_b,
      'result', v_suggestion.proposed_result,
      'status', 'confirmed',
      'createdAt', clock_timestamp()
    ));
    v_notebook := jsonb_set(v_notebook, '{recipes}', v_recipes, true);
    v_notebook := jsonb_set(v_notebook, '{nextId}', to_jsonb(v_next_id + 1), true);

    update public.recipe_notebooks
    set notebook = v_notebook,
        updated_at = now()
    where user_id = v_suggestion.notebook_id;
  end if;

  update public.notebook_suggestions
  set status = 'approved'
  where id = v_suggestion.id;

  -- Same nested JSON key format used by the browser's recipeContributionKey().
  if v_suggestion.ingredient_a < v_suggestion.ingredient_b then
    v_recipe_key := '[[' || to_json(v_suggestion.ingredient_a)::text || ',' || to_json(v_suggestion.ingredient_b)::text || ']]';
  else
    v_recipe_key := '[[' || to_json(v_suggestion.ingredient_b)::text || ',' || to_json(v_suggestion.ingredient_a)::text || ']]';
  end if;

  insert into public.recipe_contributions (notebook_owner, user_id, recipe_key)
  values (v_suggestion.notebook_id, v_suggestion.user_id, v_recipe_key)
  on conflict (notebook_owner, user_id, recipe_key) do nothing;
end;
$$;

revoke all on function public.set_notebook_member_role(uuid, text) from public;
revoke all on function public.approve_notebook_suggestion_by_reviewer(text) from public;
grant execute on function public.set_notebook_member_role(uuid, text) to authenticated;
grant execute on function public.approve_notebook_suggestion_by_reviewer(text) to authenticated;
