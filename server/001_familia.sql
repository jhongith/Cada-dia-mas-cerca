-- Nícol avanza · familia en línea: vales, chat y desafíos en vivo
-- Acceso solo por funciones (security definer) con un token por celular.
-- Las tablas quedan cerradas para anon/authenticated (RLS activo y sin políticas).

create extension if not exists pgcrypto with schema extensions;

create table if not exists public.familias (
  id uuid primary key default gen_random_uuid(),
  codigo text not null unique,
  creada timestamptz not null default now()
);

create table if not exists public.miembros (
  id uuid primary key default gen_random_uuid(),
  familia_id uuid not null references public.familias(id) on delete cascade,
  nombre text not null check (char_length(nombre) between 1 and 24),
  rol text not null check (rol in ('estudiante', 'familia')),
  token_hash text not null unique,
  creado timestamptz not null default now(),
  visto timestamptz not null default now()
);
create index if not exists miembros_familia_idx on public.miembros (familia_id);

create table if not exists public.progreso (
  familia_id uuid primary key references public.familias(id) on delete cascade,
  datos jsonb not null default '{}'::jsonb,
  actualizado timestamptz not null default now()
);

create table if not exists public.vales (
  id text primary key check (char_length(id) between 1 and 64),
  familia_id uuid not null references public.familias(id) on delete cascade,
  miembro_id uuid not null references public.miembros(id) on delete cascade,
  clave text not null check (char_length(clave) between 1 and 8),
  premio text not null check (char_length(premio) between 1 and 60),
  motivo text not null default '' check (char_length(motivo) <= 140),
  fecha date not null,
  codigo text not null check (char_length(codigo) between 4 and 12),
  creado timestamptz not null default now(),
  canjeado timestamptz,
  canjeado_por uuid references public.miembros(id) on delete set null
);
create index if not exists vales_familia_idx on public.vales (familia_id);

create table if not exists public.mensajes (
  id bigint generated always as identity primary key,
  familia_id uuid not null references public.familias(id) on delete cascade,
  miembro_id uuid references public.miembros(id) on delete set null,
  nombre text not null,
  texto text not null check (char_length(texto) between 1 and 500),
  tipo text not null default 'texto' check (tipo in ('texto', 'sistema')),
  creado timestamptz not null default now()
);
create index if not exists mensajes_familia_idx on public.mensajes (familia_id, id);
create index if not exists mensajes_miembro_idx on public.mensajes (miembro_id, creado);

create table if not exists public.retos (
  id uuid primary key default gen_random_uuid(),
  familia_id uuid not null references public.familias(id) on delete cascade,
  creador uuid not null references public.miembros(id) on delete cascade,
  premio text not null default '' check (char_length(premio) <= 60),
  estado text not null default 'sala' check (estado in ('sala', 'jugando', 'fin', 'cancelado')),
  n int not null default 10 check (n between 3 and 15),
  seg int not null default 20 check (seg between 10 and 60),
  inicio timestamptz,
  ganador uuid references public.miembros(id) on delete set null,
  creado timestamptz not null default now()
);
create index if not exists retos_familia_idx on public.retos (familia_id, creado desc);
create index if not exists retos_creador_idx on public.retos (creador);
create index if not exists retos_ganador_idx on public.retos (ganador);

create table if not exists public.reto_preguntas (
  reto_id uuid not null references public.retos(id) on delete cascade,
  idx int not null,
  pregunta jsonb not null,
  correcta int not null check (correcta between 0 and 3),
  sustento text not null default '',
  primary key (reto_id, idx)
);

create table if not exists public.reto_jugadores (
  reto_id uuid not null references public.retos(id) on delete cascade,
  miembro_id uuid not null references public.miembros(id) on delete cascade,
  nombre text not null,
  aciertos int not null default 0,
  ms int not null default 0,
  respondidas int not null default 0,
  unido timestamptz not null default now(),
  primary key (reto_id, miembro_id)
);
create index if not exists reto_jugadores_miembro_idx on public.reto_jugadores (miembro_id);

create table if not exists public.reto_respuestas (
  reto_id uuid not null,
  miembro_id uuid not null,
  idx int not null,
  opcion int not null,
  correcta boolean not null,
  ms int not null,
  primary key (reto_id, miembro_id, idx),
  foreign key (reto_id, miembro_id) references public.reto_jugadores(reto_id, miembro_id) on delete cascade
);

create index if not exists vales_miembro_idx on public.vales (miembro_id);
create index if not exists vales_canjeado_por_idx on public.vales (canjeado_por);

alter table public.familias enable row level security;
alter table public.miembros enable row level security;
alter table public.progreso enable row level security;
alter table public.vales enable row level security;
alter table public.mensajes enable row level security;
alter table public.retos enable row level security;
alter table public.reto_preguntas enable row level security;
alter table public.reto_jugadores enable row level security;
alter table public.reto_respuestas enable row level security;

-- ───────────────────────── utilidades internas

create or replace function public._codigo(n int) returns text
language sql volatile set search_path = public, extensions as $$
  select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', (get_byte(b, i) % 32) + 1, 1), '' order by i)
  from (select extensions.gen_random_bytes(n) as b) x, generate_series(0, n - 1) as i
$$;

create or replace function public._hash(p_token text) returns text
language plpgsql immutable set search_path = public, extensions as $$
begin
  if p_token is null or char_length(p_token) < 24 or char_length(p_token) > 100 then
    raise exception 'Token inválido.';
  end if;
  return encode(extensions.digest(p_token, 'sha256'), 'hex');
end $$;

create or replace function public._yo(p_token text) returns public.miembros
language plpgsql security definer set search_path = public, extensions as $$
declare m public.miembros;
begin
  select * into m from public.miembros where token_hash = public._hash(p_token);
  if not found then
    raise exception 'Este celular ya no está en la familia.' using hint = 'SIN_FAMILIA';
  end if;
  if m.visto < now() - interval '1 minute' then
    update public.miembros set visto = now() where id = m.id;
  end if;
  return m;
end $$;

create or replace function public._sistema(p_familia uuid, p_texto text) returns void
language sql security definer set search_path = public as $$
  insert into public.mensajes (familia_id, miembro_id, nombre, texto, tipo)
  values (p_familia, null, 'Nícol avanza', left(p_texto, 500), 'sistema')
$$;

create or replace function public._reto_json(p_reto uuid, p_yo uuid) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'id', t.id, 'estado', t.estado, 'premio', t.premio, 'n', t.n, 'seg', t.seg,
    'inicio', t.inicio, 'creado', t.creado,
    'creador', t.creador, 'creador_nombre', (select nombre from public.miembros where id = t.creador),
    'ganador', t.ganador, 'ganador_nombre', (select nombre from public.miembros where id = t.ganador),
    'jugadores', (select coalesce(json_agg(json_build_object('id', j.miembro_id, 'nombre', j.nombre, 'aciertos', j.aciertos,
                    'ms', j.ms, 'respondidas', j.respondidas) order by j.aciertos desc, j.ms, j.unido), '[]'::json)
                  from public.reto_jugadores j where j.reto_id = t.id),
    'preguntas', case when t.estado in ('jugando', 'fin')
                       and exists (select 1 from public.reto_jugadores j where j.reto_id = t.id and j.miembro_id = p_yo)
                  then (select json_agg(json_build_object('idx', q.idx, 'q', q.pregunta) order by q.idx)
                        from public.reto_preguntas q where q.reto_id = t.id) end,
    'mias', (select coalesce(json_agg(json_build_object('idx', r.idx, 'opcion', r.opcion, 'ok', r.correcta) order by r.idx), '[]'::json)
             from public.reto_respuestas r where r.reto_id = t.id and r.miembro_id = p_yo),
    'soluciones', case when t.estado = 'fin'
                  then (select json_agg(json_build_object('idx', q.idx, 'c', q.correcta, 'e', q.sustento) order by q.idx)
                        from public.reto_preguntas q where q.reto_id = t.id) end
  )
  from public.retos t where t.id = p_reto
$$;

create or replace function public._cerrar_reto(p_reto uuid) returns void
language plpgsql security definer set search_path = public, extensions as $$
declare
  t public.retos;
  w public.reto_jugadores;
  c text;
  hoy date := (now() at time zone 'America/La_Paz')::date;
begin
  select * into t from public.retos where id = p_reto for update;
  if not found or t.estado in ('fin', 'cancelado') then return; end if;
  if t.estado = 'sala' then
    update public.retos set estado = 'cancelado' where id = t.id;
    perform public._sistema(t.familia_id, 'El desafío se cerró porque nadie lo empezó.');
    return;
  end if;
  select * into w from public.reto_jugadores where reto_id = t.id order by aciertos desc, ms asc, unido asc limit 1;
  if found and w.aciertos > 0 then
    update public.retos set estado = 'fin', ganador = w.miembro_id where id = t.id;
    if t.premio <> '' then
      c := public._codigo(8);
      insert into public.vales (id, familia_id, miembro_id, clave, premio, motivo, fecha, codigo)
      values ('R-' || replace(t.id::text, '-', ''), t.familia_id, w.miembro_id, 'R', t.premio,
              'por ganar el desafío del ' || to_char(hoy, 'DD/MM') || ' con ' || w.aciertos || ' de ' || t.n,
              hoy, substr(c, 1, 4) || '-' || substr(c, 5, 4))
      on conflict (id) do nothing;
    end if;
    perform public._sistema(t.familia_id, '🏆 ' || w.nombre || ' ganó el desafío con ' || w.aciertos || ' de ' || t.n
      || case when t.premio <> '' then ' y se lleva ' || t.premio || '.' else '.' end);
  else
    update public.retos set estado = 'fin' where id = t.id;
    perform public._sistema(t.familia_id, 'El desafío terminó sin aciertos. ¡La próxima será!');
  end if;
end $$;

create or replace function public._limpiar_retos(p_familia uuid) returns void
language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in
    select id from public.retos
    where familia_id = p_familia
      and ((estado = 'jugando' and now() > inicio + make_interval(secs => n * seg + 3))
        or (estado = 'sala' and creado < now() - interval '30 minutes'))
  loop
    perform public._cerrar_reto(r.id);
  end loop;
end $$;

-- ───────────────────────── familia

create or replace function public.crear_familia(p_token text, p_nombre text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare
  h text := public._hash(p_token);
  m public.miembros;
  f public.familias;
  c text;
  n text := left(btrim(coalesce(p_nombre, '')), 24);
begin
  select * into m from public.miembros where token_hash = h;
  if found then
    select * into f from public.familias where id = m.familia_id;
    return json_build_object('codigo', f.codigo, 'miembro', m.id, 'rol', m.rol, 'nombre', m.nombre);
  end if;
  if (select count(*) from public.familias where creada > now() - interval '1 hour') >= 60 then
    raise exception 'Hay demasiadas familias nuevas en este momento. Intenta en un rato.';
  end if;
  if n = '' then n := 'Estudiante'; end if;
  loop
    c := public._codigo(8);
    exit when not exists (select 1 from public.familias where codigo = c);
  end loop;
  insert into public.familias (codigo) values (c) returning * into f;
  insert into public.miembros (familia_id, nombre, rol, token_hash) values (f.id, n, 'estudiante', h) returning * into m;
  perform public._sistema(f.id, n || ' creó la familia. Comparte el código para que se unan.');
  return json_build_object('codigo', f.codigo, 'miembro', m.id, 'rol', m.rol, 'nombre', m.nombre);
end $$;

create or replace function public.unirse_familia(p_token text, p_codigo text, p_nombre text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare
  h text := public._hash(p_token);
  m public.miembros;
  f public.familias;
  c text := upper(regexp_replace(coalesce(p_codigo, ''), '[^A-Za-z0-9]', '', 'g'));
  n text := left(btrim(coalesce(p_nombre, '')), 24);
begin
  if n = '' then raise exception 'Escribe tu nombre.'; end if;
  select * into f from public.familias where codigo = c;
  if not found then raise exception 'No existe una familia con ese código.'; end if;
  select * into m from public.miembros where token_hash = h;
  if found then
    if m.familia_id <> f.id then raise exception 'Este celular ya está en otra familia. Primero sal de ella.'; end if;
    return json_build_object('codigo', f.codigo, 'miembro', m.id, 'rol', m.rol, 'nombre', m.nombre);
  end if;
  if (select count(*) from public.miembros where familia_id = f.id) >= 8 then
    raise exception 'La familia ya tiene 8 personas.';
  end if;
  insert into public.miembros (familia_id, nombre, rol, token_hash) values (f.id, n, 'familia', h) returning * into m;
  perform public._sistema(f.id, n || ' se unió a la familia.');
  return json_build_object('codigo', f.codigo, 'miembro', m.id, 'rol', m.rol, 'nombre', m.nombre);
end $$;

create or replace function public.salir_familia(p_token text) returns void
language plpgsql security definer set search_path = public as $$
declare m public.miembros := public._yo(p_token);
begin
  if m.rol = 'estudiante' then raise exception 'La estudiante no puede salir de su familia; puede quitar a otras personas.'; end if;
  delete from public.miembros where id = m.id;
  perform public._sistema(m.familia_id, m.nombre || ' salió de la familia.');
end $$;

create or replace function public.quitar_miembro(p_token text, p_miembro uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m public.miembros := public._yo(p_token); n text;
begin
  if m.rol <> 'estudiante' then raise exception 'Solo la estudiante puede quitar personas de la familia.'; end if;
  delete from public.miembros where id = p_miembro and familia_id = m.familia_id and id <> m.id returning nombre into n;
  if n is null then raise exception 'Esa persona no está en la familia.'; end if;
  perform public._sistema(m.familia_id, n || ' ya no está en la familia.');
end $$;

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
    'miembros', (select coalesce(json_agg(json_build_object('id', x.id, 'nombre', x.nombre, 'rol', x.rol, 'visto', x.visto) order by x.creado), '[]'::json)
                 from public.miembros x where x.familia_id = f.id),
    'progreso', (select json_build_object('datos', p.datos, 'actualizado', p.actualizado) from public.progreso p where p.familia_id = f.id),
    'vales', (select coalesce(json_agg(json_build_object('id', v.id, 'miembro', v.miembro_id, 'dueno', d.nombre, 'clave', v.clave,
                'premio', v.premio, 'motivo', v.motivo, 'fecha', v.fecha, 'codigo', v.codigo, 'canjeado', v.canjeado, 'por', c.nombre)
                order by v.creado desc), '[]'::json)
              from public.vales v join public.miembros d on d.id = v.miembro_id
              left join public.miembros c on c.id = v.canjeado_por
              where v.familia_id = f.id),
    'mensajes', (select coalesce(json_agg(json_build_object('id', z.id, 'nombre', z.nombre, 'texto', z.texto, 'tipo', z.tipo,
                   'creado', z.creado, 'mio', z.miembro_id is not distinct from m.id) order by z.id), '[]'::json)
                 from (select * from public.mensajes where familia_id = f.id and id > coalesce(p_desde, 0) order by id desc limit 60) z),
    'retos', (select coalesce(json_agg(public._reto_json(t.id, m.id) order by t.creado desc), '[]'::json)
              from public.retos t
              where t.familia_id = f.id
                and (t.estado in ('sala', 'jugando') or (t.estado = 'fin' and t.inicio > now() - interval '20 minutes')))
  );
end $$;

create or replace function public.publicar_progreso(p_token text, p_datos jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare m public.miembros := public._yo(p_token);
begin
  if m.rol <> 'estudiante' then raise exception 'Solo la estudiante publica su avance.'; end if;
  if p_datos is null or jsonb_typeof(p_datos) <> 'object' or octet_length(p_datos::text) > 2000 then
    raise exception 'Datos de avance inválidos.';
  end if;
  insert into public.progreso (familia_id, datos, actualizado) values (m.familia_id, p_datos, now())
  on conflict (familia_id) do update set datos = excluded.datos, actualizado = now();
end $$;

-- ───────────────────────── vales

create or replace function public.subir_vales(p_token text, p_vales jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare m public.miembros := public._yo(p_token); e jsonb; k int := 0;
begin
  if p_vales is null or jsonb_typeof(p_vales) <> 'array' or jsonb_array_length(p_vales) > 60 then
    raise exception 'Lista de vales inválida.';
  end if;
  for e in select value from jsonb_array_elements(p_vales) loop
    if coalesce(e->>'id', '') = '' or char_length(e->>'id') > 64 or coalesce(btrim(e->>'p'), '') = ''
       or coalesce(e->>'c', '') = '' or (e->>'d') !~ '^\d{4}-\d{2}-\d{2}$' then
      continue;
    end if;
    insert into public.vales (id, familia_id, miembro_id, clave, premio, motivo, fecha, codigo, canjeado)
    values (e->>'id', m.familia_id, m.id, left(coalesce(e->>'k', '?'), 8), left(btrim(e->>'p'), 60), left(coalesce(e->>'r', ''), 140),
            (e->>'d')::date, left(e->>'c', 12),
            case when (e->>'x') ~ '^\d{4}-\d{2}-\d{2}' then ((e->>'x')::date)::timestamptz end)
    on conflict (id) do update set canjeado = coalesce(public.vales.canjeado, excluded.canjeado)
      where public.vales.familia_id = m.familia_id and public.vales.miembro_id = m.id;
    k := k + 1;
  end loop;
  return k;
end $$;

create or replace function public.canjear_vale(p_token text, p_id text, p_codigo text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.miembros := public._yo(p_token); v public.vales; dueno text; quien text;
begin
  select * into v from public.vales where id = p_id and familia_id = m.familia_id for update;
  if not found then return json_build_object('estado', 'no_existe'); end if;
  select nombre into dueno from public.miembros where id = v.miembro_id;
  if upper(regexp_replace(coalesce(p_codigo, ''), '[^A-Za-z0-9]', '', 'g')) <> upper(regexp_replace(v.codigo, '[^A-Za-z0-9]', '', 'g')) then
    return json_build_object('estado', 'codigo');
  end if;
  if v.miembro_id = m.id then
    return json_build_object('estado', 'propio', 'premio', v.premio, 'dueno', dueno);
  end if;
  if v.canjeado is not null then
    select nombre into quien from public.miembros where id = v.canjeado_por;
    return json_build_object('estado', 'ya', 'premio', v.premio, 'dueno', dueno, 'canjeado', v.canjeado, 'por', quien);
  end if;
  update public.vales set canjeado = now(), canjeado_por = m.id where id = v.id;
  perform public._sistema(m.familia_id, '🎁 ' || m.nombre || ' canjeó el vale de ' || dueno || ': ' || v.premio || '.');
  return json_build_object('estado', 'ok', 'premio', v.premio, 'dueno', dueno, 'canjeado', now(), 'por', m.nombre);
end $$;

-- ───────────────────────── chat

create or replace function public.enviar_mensaje(p_token text, p_texto text) returns json
language plpgsql security definer set search_path = public as $$
declare m public.miembros := public._yo(p_token); tx text := btrim(coalesce(p_texto, '')); r public.mensajes;
begin
  if tx = '' then raise exception 'Escribe un mensaje.'; end if;
  if char_length(tx) > 500 then raise exception 'El mensaje es muy largo (máximo 500 letras).'; end if;
  if (select count(*) from public.mensajes where miembro_id = m.id and creado > now() - interval '1 minute') >= 20 then
    raise exception 'Vas muy rápido. Espera un momento.';
  end if;
  insert into public.mensajes (familia_id, miembro_id, nombre, texto) values (m.familia_id, m.id, m.nombre, tx) returning * into r;
  return json_build_object('id', r.id, 'creado', r.creado);
end $$;

-- ───────────────────────── desafíos en vivo

create or replace function public.crear_reto(p_token text, p_premio text, p_preguntas jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare
  m public.miembros := public._yo(p_token);
  t public.retos;
  e jsonb;
  i int := 0;
  pr text := left(btrim(coalesce(p_premio, '')), 60);
begin
  perform public._limpiar_retos(m.familia_id);
  if exists (select 1 from public.retos where familia_id = m.familia_id and estado in ('sala', 'jugando')) then
    raise exception 'Ya hay un desafío abierto. Únete a ese o espera a que termine.';
  end if;
  if p_preguntas is null or jsonb_typeof(p_preguntas) <> 'array' or jsonb_array_length(p_preguntas) not between 3 and 15 then
    raise exception 'Las preguntas del desafío no son válidas.';
  end if;
  insert into public.retos (familia_id, creador, premio, n) values (m.familia_id, m.id, pr, jsonb_array_length(p_preguntas)) returning * into t;
  for e in select value from jsonb_array_elements(p_preguntas) loop
    if jsonb_typeof(e->'o') is distinct from 'array' or jsonb_array_length(e->'o') <> 4
       or coalesce(e->>'c', '') !~ '^[0-3]$' or char_length(coalesce(e->>'t', '')) not between 3 and 600
       or exists (select 1 from jsonb_array_elements(e->'o') x where jsonb_typeof(x) <> 'string' or char_length(x #>> '{}') not between 1 and 300) then
      raise exception 'Las preguntas del desafío no son válidas.';
    end if;
    insert into public.reto_preguntas (reto_id, idx, pregunta, correcta, sustento)
    values (t.id, i, jsonb_build_object('a', left(coalesce(e->>'a', ''), 4), 's', left(coalesce(e->>'s', ''), 60), 't', e->>'t', 'o', e->'o'),
            (e->>'c')::int, left(coalesce(e->>'e', ''), 600));
    i := i + 1;
  end loop;
  insert into public.reto_jugadores (reto_id, miembro_id, nombre) values (t.id, m.id, m.nombre);
  perform public._sistema(m.familia_id, '⚔️ ' || m.nombre || ' abrió un desafío'
    || case when pr <> '' then ': el ganador se lleva ' || pr else '' end || '. ¡Entra a la sala!');
  return public._reto_json(t.id, m.id);
end $$;

create or replace function public.unirse_reto(p_token text, p_reto uuid) returns json
language plpgsql security definer set search_path = public as $$
declare m public.miembros := public._yo(p_token); t public.retos;
begin
  select * into t from public.retos where id = p_reto and familia_id = m.familia_id for update;
  if not found then raise exception 'Ese desafío no existe.'; end if;
  if exists (select 1 from public.reto_jugadores where reto_id = t.id and miembro_id = m.id) then
    return public._reto_json(t.id, m.id);
  end if;
  if t.estado <> 'sala' then raise exception 'Ese desafío ya empezó o terminó.'; end if;
  if (select count(*) from public.reto_jugadores where reto_id = t.id) >= 4 then raise exception 'La sala ya tiene 4 jugadores.'; end if;
  insert into public.reto_jugadores (reto_id, miembro_id, nombre) values (t.id, m.id, m.nombre);
  return public._reto_json(t.id, m.id);
end $$;

create or replace function public.salir_reto(p_token text, p_reto uuid) returns void
language plpgsql security definer set search_path = public as $$
declare m public.miembros := public._yo(p_token); t public.retos;
begin
  select * into t from public.retos where id = p_reto and familia_id = m.familia_id for update;
  if not found or t.estado <> 'sala' then return; end if;
  if t.creador = m.id then
    update public.retos set estado = 'cancelado' where id = t.id;
    perform public._sistema(m.familia_id, m.nombre || ' canceló el desafío.');
  else
    delete from public.reto_jugadores where reto_id = t.id and miembro_id = m.id;
  end if;
end $$;

create or replace function public.iniciar_reto(p_token text, p_reto uuid) returns json
language plpgsql security definer set search_path = public as $$
declare m public.miembros := public._yo(p_token); t public.retos;
begin
  select * into t from public.retos where id = p_reto and familia_id = m.familia_id for update;
  if not found then raise exception 'Ese desafío no existe.'; end if;
  if t.creador <> m.id then raise exception 'Solo quien creó el desafío puede empezarlo.'; end if;
  if t.estado <> 'sala' then raise exception 'El desafío ya empezó.'; end if;
  if (select count(*) from public.reto_jugadores where reto_id = t.id) < 2 then
    raise exception 'Se necesitan al menos 2 jugadores.';
  end if;
  update public.retos set estado = 'jugando', inicio = now() + interval '5 seconds' where id = t.id;
  return public._reto_json(t.id, m.id);
end $$;

create or replace function public.responder_reto(p_token text, p_reto uuid, p_idx int, p_opcion int) returns json
language plpgsql security definer set search_path = public as $$
declare
  m public.miembros := public._yo(p_token);
  t public.retos;
  q public.reto_preguntas;
  ya public.reto_respuestas;
  t0 timestamptz;
  ok boolean;
  v_ms int;
begin
  select * into t from public.retos where id = p_reto and familia_id = m.familia_id;
  if not found then raise exception 'Ese desafío no existe.'; end if;
  if t.estado <> 'jugando' then raise exception 'El desafío no está en juego.'; end if;
  if not exists (select 1 from public.reto_jugadores where reto_id = t.id and miembro_id = m.id) then
    raise exception 'No estás en este desafío.';
  end if;
  select * into q from public.reto_preguntas where reto_id = t.id and idx = p_idx;
  if not found then raise exception 'Pregunta inválida.'; end if;
  select * into ya from public.reto_respuestas where reto_id = t.id and miembro_id = m.id and idx = p_idx;
  if found then return json_build_object('ok', ya.correcta, 'c', q.correcta, 'e', q.sustento, 'repetida', true); end if;
  t0 := t.inicio + make_interval(secs => p_idx * t.seg);
  if now() < t0 - interval '1 second' or now() > t0 + make_interval(secs => t.seg + 2) then
    raise exception 'Se acabó el tiempo de esa pregunta.';
  end if;
  ok := coalesce(p_opcion, -1) = q.correcta;
  v_ms := least(greatest(round(extract(epoch from (now() - t0)) * 1000)::int, 0), t.seg * 1000);
  insert into public.reto_respuestas (reto_id, miembro_id, idx, opcion, correcta, ms)
  values (t.id, m.id, p_idx, coalesce(p_opcion, -1), ok, v_ms);
  update public.reto_jugadores j
     set respondidas = j.respondidas + 1, aciertos = j.aciertos + ok::int, ms = j.ms + v_ms
   where j.reto_id = t.id and j.miembro_id = m.id;
  return json_build_object('ok', ok, 'c', q.correcta, 'e', q.sustento);
end $$;

-- ───────────────────────── permisos: solo las funciones públicas, nada de tablas

revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
revoke execute on all functions in schema public from public;
revoke execute on all functions in schema public from anon, authenticated;
grant execute on function
  public.crear_familia(text, text),
  public.unirse_familia(text, text, text),
  public.salir_familia(text),
  public.quitar_miembro(text, uuid),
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
