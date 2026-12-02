-- Nicol avanza · un solo vale por premio para cada estudiante
-- Si el mismo premio (nivel, simulacro o meta) se ganó también en otro celular, la segunda copia no se guarda.
-- Los vales de desafíos ('R') pueden repetirse.

create or replace function public.subir_vales(p_token text, p_vales jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare m public.miembros := public._yo(p_token); e jsonb; k int := 0; cl text;
begin
  if p_vales is null or jsonb_typeof(p_vales) <> 'array' or jsonb_array_length(p_vales) > 60 then
    raise exception 'Lista de vales inválida.';
  end if;
  for e in select value from jsonb_array_elements(p_vales) loop
    if coalesce(e->>'id', '') = '' or char_length(e->>'id') > 64 or coalesce(btrim(e->>'p'), '') = ''
       or coalesce(e->>'c', '') = '' or (e->>'d') !~ '^\d{4}-\d{2}-\d{2}$' then
      continue;
    end if;
    cl := left(coalesce(e->>'k', '?'), 8);
    if cl <> 'R' and exists (select 1 from public.vales where miembro_id = m.id and clave = cl and id <> e->>'id') then
      continue;
    end if;
    insert into public.vales (id, familia_id, miembro_id, clave, premio, motivo, fecha, codigo, canjeado)
    values (e->>'id', m.familia_id, m.id, cl, left(btrim(e->>'p'), 60), left(coalesce(e->>'r', ''), 140),
            (e->>'d')::date, left(e->>'c', 12),
            case when (e->>'x') ~ '^\d{4}-\d{2}-\d{2}' then ((e->>'x')::date)::timestamptz end)
    on conflict (id) do update set canjeado = coalesce(public.vales.canjeado, excluded.canjeado)
      where public.vales.familia_id = m.familia_id and public.vales.miembro_id = m.id;
    k := k + 1;
  end loop;
  return k;
end $$;

revoke execute on function public.subir_vales(text, jsonb) from public;
grant execute on function public.subir_vales(text, jsonb) to anon, authenticated;
