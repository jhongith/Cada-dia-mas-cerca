-- Nicol avanza · fotos de perfil, cambio de nombre y corrección del celular de la estudiante

alter table public.miembros add column if not exists foto text;
alter table public.miembros add column if not exists foto_v int not null default 0;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'miembros_foto_ok') then
    alter table public.miembros add constraint miembros_foto_ok
      check (foto is null or (char_length(foto) <= 60000 and foto ~ '^data:image/(jpeg|webp);base64,[A-Za-z0-9+/=]+$'));
  end if;
end $$;

create or replace function public._sistema(p_familia uuid, p_texto text) returns void
language sql security definer set search_path = public as $$
  insert into public.mensajes (familia_id, miembro_id, nombre, texto, tipo)
  values (p_familia, null, 'Nicol avanza', left(p_texto, 500), 'sistema')
$$;

-- unirse: ahora el celular de la estudiante también puede unirse con el código (si la familia aún no lo tiene)
drop function if exists public.unirse_familia(text, text, text);
create or replace function public.unirse_familia(p_token text, p_codigo text, p_nombre text, p_estudiante boolean default false) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare
  h text := public._hash(p_token);
  m public.miembros;
  f public.familias;
  c text := upper(regexp_replace(coalesce(p_codigo, ''), '[^A-Za-z0-9]', '', 'g'));
  n text := left(btrim(coalesce(p_nombre, '')), 24);
  r text := case when coalesce(p_estudiante, false) then 'estudiante' else 'familia' end;
begin
  if n = '' then raise exception 'Escribe tu nombre.'; end if;
  select * into f from public.familias where codigo = c;
  if not found then raise exception 'No existe una familia con ese código.'; end if;
  select * into m from public.miembros where token_hash = h;
  if found then
    if m.familia_id <> f.id then raise exception 'Este celular ya está en otra familia. Primero sal de ella.'; end if;
    return json_build_object('codigo', f.codigo, 'miembro', m.id, 'rol', m.rol, 'nombre', m.nombre);
  end if;
  if r = 'estudiante' and exists (select 1 from public.miembros where familia_id = f.id and rol = 'estudiante') then
    raise exception 'Esta familia ya tiene el celular de la estudiante. Si eres de la familia, desmarca «Soy Nicol».';
  end if;
  if (select count(*) from public.miembros where familia_id = f.id) >= 8 then
    raise exception 'La familia ya tiene 8 personas.';
  end if;
  insert into public.miembros (familia_id, nombre, rol, token_hash) values (f.id, n, r, h) returning * into m;
  perform public._sistema(f.id, n || case when r = 'estudiante' then ' se unió con su celular de estudiante.' else ' se unió a la familia.' end);
  return json_build_object('codigo', f.codigo, 'miembro', m.id, 'rol', m.rol, 'nombre', m.nombre);
end $$;

-- «Este no es el celular de la estudiante»: el perfil pasa a ser de familia y su avance se borra
create or replace function public.ser_familia(p_token text, p_nombre text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.miembros := public._yo(p_token); n text := left(btrim(coalesce(p_nombre, '')), 24);
begin
  if n = '' then raise exception 'Escribe tu nombre.'; end if;
  if m.rol <> 'estudiante' then raise exception 'Este celular ya es de la familia.'; end if;
  update public.miembros set rol = 'familia', nombre = n where id = m.id;
  delete from public.progreso where familia_id = m.familia_id;
  perform public._sistema(m.familia_id, 'Este perfil ahora es de ' || n || '. La estudiante puede unirse con el código desde su celular.');
  return json_build_object('miembro', m.id, 'rol', 'familia', 'nombre', n);
end $$;

create or replace function public.renombrar(p_token text, p_nombre text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.miembros := public._yo(p_token); v_nombre text := left(btrim(coalesce(p_nombre, '')), 24);
begin
  if v_nombre = '' then raise exception 'Escribe tu nombre.'; end if;
  update public.miembros set nombre = v_nombre where id = m.id;
  update public.reto_jugadores j set nombre = v_nombre
    from public.retos t where t.id = j.reto_id and j.miembro_id = m.id and t.estado in ('sala', 'jugando');
  return json_build_object('miembro', m.id, 'nombre', v_nombre);
end $$;

create or replace function public.poner_foto(p_token text, p_foto text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.miembros := public._yo(p_token); v int;
begin
  if p_foto is not null and (char_length(p_foto) > 60000 or p_foto !~ '^data:image/(jpeg|webp);base64,[A-Za-z0-9+/=]+$') then
    raise exception 'La foto no es válida o es muy pesada.';
  end if;
  update public.miembros set foto = p_foto, foto_v = foto_v + 1 where id = m.id returning foto_v into v;
  return json_build_object('miembro', m.id, 'foto_v', v);
end $$;

create or replace function public.fotos(p_token text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.miembros := public._yo(p_token);
begin
  return (select coalesce(json_agg(json_build_object('id', x.id, 'v', x.foto_v, 'foto', x.foto)), '[]'::json)
          from public.miembros x where x.familia_id = m.familia_id);
end $$;

-- estado: incluye la versión de la foto de cada persona y quién escribió cada mensaje
create or replace function public.estado(p_token text, p_desde bigint default 0) returns json
language plpgsql security definer set search_path = public as $$
declare m public.miembros := public._yo(p_token); f public.familias;
begin
  select * into f from public.familias where id = m.familia_id;
  perform public._limpiar_retos(f.id);
  return json_build_object(
    'ahora', now(),
    'yo', json_build_object('id', m.id, 'nombre', m.nombre, 'rol', m.rol),
    'codigo', f.codigo,
    'miembros', (select coalesce(json_agg(json_build_object('id', x.id, 'nombre', x.nombre, 'rol', x.rol, 'visto', x.visto, 'foto_v', x.foto_v) order by x.creado), '[]'::json)
                 from public.miembros x where x.familia_id = f.id),
    'progreso', (select json_build_object('datos', p.datos, 'actualizado', p.actualizado) from public.progreso p where p.familia_id = f.id),
    'vales', (select coalesce(json_agg(json_build_object('id', v.id, 'miembro', v.miembro_id, 'dueno', d.nombre, 'clave', v.clave,
                'premio', v.premio, 'motivo', v.motivo, 'fecha', v.fecha, 'codigo', v.codigo, 'canjeado', v.canjeado, 'por', c.nombre)
                order by v.creado desc), '[]'::json)
              from public.vales v join public.miembros d on d.id = v.miembro_id
              left join public.miembros c on c.id = v.canjeado_por
              where v.familia_id = f.id),
    'mensajes', (select coalesce(json_agg(json_build_object('id', z.id, 'nombre', z.nombre, 'texto', z.texto, 'tipo', z.tipo,
                   'creado', z.creado, 'miembro', z.miembro_id, 'mio', z.miembro_id is not distinct from m.id) order by z.id), '[]'::json)
                 from (select * from public.mensajes where familia_id = f.id and id > coalesce(p_desde, 0) order by id desc limit 60) z),
    'retos', (select coalesce(json_agg(public._reto_json(t.id, m.id) order by t.creado desc), '[]'::json)
              from public.retos t
              where t.familia_id = f.id
                and (t.estado in ('sala', 'jugando') or (t.estado = 'fin' and t.inicio > now() - interval '20 minutes')))
  );
end $$;

revoke all on all tables in schema public from anon, authenticated;
revoke execute on all functions in schema public from public;
revoke execute on all functions in schema public from anon, authenticated;
grant execute on function
  public.crear_familia(text, text),
  public.unirse_familia(text, text, text, boolean),
  public.salir_familia(text),
  public.quitar_miembro(text, uuid),
  public.ser_familia(text, text),
  public.renombrar(text, text),
  public.poner_foto(text, text),
  public.fotos(text),
  public.estado(text, bigint),
  public.publicar_progreso(text, jsonb),
  public.subir_vales(text, jsonb),
  public.canjear_vale(text, text, text),
  public.enviar_mensaje(text, text),
  public.crear_reto(text, text, jsonb),
  public.unirse_reto(text, uuid),
  public.salir_reto(text, uuid),
  public.iniciar_reto(text, uuid),
  public.responder_reto(text, uuid, int, int)
to anon, authenticated;
