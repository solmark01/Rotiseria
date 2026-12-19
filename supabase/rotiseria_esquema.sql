-- ============================================================
-- Rotisería · Página de pedidos online
-- Ejecutar UNA vez en Supabase -> SQL Editor -> Run
-- Convive con otras apps en el mismo proyecto (prefijo rotis_).
-- ============================================================

create extension if not exists pgcrypto;

-- ---------- Tablas ----------

create table if not exists public.rotis_shops (
  id uuid primary key default gen_random_uuid(),
  slug text unique not null check (slug ~ '^[a-z0-9][a-z0-9-]{1,38}[a-z0-9]$'),
  name text not null default '',
  address text not null default '',
  phone text not null default '',
  logo text not null default '',
  -- [{ id, nombre, precio, precioKg, porPeso, desc }]
  platos jsonb not null default '[]'::jsonb,
  zona text not null default 'America/Argentina/Buenos_Aires',
  activo boolean not null default true,
  creado timestamptz not null default now(),
  actualizado timestamptz not null default now()
);

create table if not exists public.rotis_shop_keys (
  shop_id uuid primary key references public.rotis_shops(id) on delete cascade,
  secret_hash text not null
);

create table if not exists public.rotis_pedidos (
  id uuid primary key default gen_random_uuid(),
  shop_id uuid not null references public.rotis_shops(id) on delete cascade,
  cliente_nombre text not null default '',
  cliente_tel text not null default '',
  cliente_dir text not null default '',
  entrega text not null default 'retiro' check (entrega in ('delivery','retiro')),
  forma_pago text not null default 'efectivo' check (forma_pago in ('efectivo','transferencia')),
  notas text not null default '',
  -- [{ platoId, nombre, precio, cantidad, porPeso }]
  items jsonb not null default '[]'::jsonb,
  total numeric(12,2) not null default 0,
  estado text not null default 'pendiente' check (estado in ('pendiente','importado','confirmado','cancelado')),
  creado timestamptz not null default now()
);

create index if not exists rotis_pedidos_shop_estado on public.rotis_pedidos (shop_id, estado);

-- ---------- Vistas públicas (solo datos no sensibles) ----------

create or replace view public.rotis_shops_publicos as
  select slug, name, address, phone, logo, platos
  from public.rotis_shops
  where activo;

-- ---------- Permisos ----------

revoke all on public.rotis_shops, public.rotis_shop_keys, public.rotis_pedidos
  from anon, authenticated;
grant select on public.rotis_shops_publicos to anon, authenticated;

-- ---------- Funciones ----------

create or replace function public._rotis_shop_por_secreto(p_slug text, p_secret text)
returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare v uuid;
begin
  if p_secret is null or length(p_secret) < 16 then return null; end if;
  select s.id into v
  from rotis_shops s join rotis_shop_keys k on k.shop_id = s.id
  where s.slug = lower(trim(p_slug)) and k.secret_hash = crypt(p_secret, k.secret_hash);
  return v;
end $$;

revoke execute on function public._rotis_shop_por_secreto(text, text) from public, anon, authenticated;

-- Crear o actualizar la página de la rotisería.
create or replace function public.rotis_shop_guardar(
  p_slug text,
  p_secret text,
  p_config jsonb,
  p_slug_anterior text default null
) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  v_slug text := lower(trim(p_slug));
  v_id uuid;
  v_old uuid;
  c jsonb := coalesce(p_config, '{}'::jsonb);
begin
  if p_secret is null or length(p_secret) < 16 then
    return jsonb_build_object('ok', false, 'error', 'Clave inválida');
  end if;
  if v_slug !~ '^[a-z0-9][a-z0-9-]{1,38}[a-z0-9]$' then
    return jsonb_build_object('ok', false, 'error', 'Dirección inválida: letras, números y guiones (3 a 40).');
  end if;

  if p_slug_anterior is not null and lower(trim(p_slug_anterior)) <> '' and lower(trim(p_slug_anterior)) <> v_slug then
    v_old := _rotis_shop_por_secreto(p_slug_anterior, p_secret);
    if v_old is not null then
      if exists (select 1 from rotis_shops where slug = v_slug and id <> v_old) then
        return jsonb_build_object('ok', false, 'error', 'Esa dirección ya está en uso.');
      end if;
      update rotis_shops set slug = v_slug, actualizado = now() where id = v_old;
    end if;
  end if;

  select id into v_id from rotis_shops where slug = v_slug;
  if v_id is null then
    insert into rotis_shops (slug) values (v_slug) returning id into v_id;
    insert into rotis_shop_keys (shop_id, secret_hash) values (v_id, crypt(p_secret, gen_salt('bf')));
  elsif _rotis_shop_por_secreto(v_slug, p_secret) is null then
    return jsonb_build_object('ok', false, 'error', 'Esa dirección ya está en uso.');
  end if;

  update rotis_shops set
    name = coalesce(nullif(c->>'name', ''), name),
    address = coalesce(c->>'address', address),
    phone = coalesce(c->>'phone', phone),
    logo = coalesce(c->>'logo', logo),
    platos = coalesce(c->'platos', platos),
    activo = true,
    actualizado = now()
  where id = v_id;

  return jsonb_build_object('ok', true, 'slug', v_slug);
end $$;

-- Leer la configuración de una página (para reconectarla en otro celular).
create or replace function public.rotis_shop_config(p_slug text, p_secret text)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare v_id uuid := _rotis_shop_por_secreto(p_slug, p_secret); v jsonb;
begin
  if v_id is null then return jsonb_build_object('ok', false); end if;
  select jsonb_build_object(
    'ok', true, 'slug', slug, 'name', name, 'address', address, 'phone', phone,
    'logo', logo, 'platos', platos
  ) into v from rotis_shops where id = v_id;
  return v;
end $$;

-- Pedido desde la página web.
create or replace function public.rotis_pedir(
  p_slug text,
  p_nombre text,
  p_telefono text,
  p_dir text default '',
  p_entrega text default 'retiro',
  p_pago text default 'efectivo',
  p_notas text default '',
  p_items jsonb default '[]'::jsonb
) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  v_shop rotis_shops%rowtype;
  v_nombre text := left(trim(coalesce(p_nombre, '')), 80);
  v_tel text := regexp_replace(coalesce(p_telefono, ''), '[^0-9]', '', 'g');
  v_dir text := left(trim(coalesce(p_dir, '')), 160);
  v_entrega text := case when p_entrega = 'delivery' then 'delivery' else 'retiro' end;
  v_pago text := case when p_pago = 'transferencia' then 'transferencia' else 'efectivo' end;
  v_items jsonb := '[]'::jsonb;
  v_total numeric := 0;
  x jsonb;
  p jsonb;
  v_cant numeric;
  v_precio numeric;
  v_peso boolean;
  v_id uuid;
  v_pend int;
begin
  select * into v_shop from rotis_shops where slug = lower(trim(p_slug)) and activo;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'La rotisería no está disponible.');
  end if;

  if length(v_nombre) < 2 then
    return jsonb_build_object('ok', false, 'error', 'Escribí tu nombre.');
  end if;
  if length(v_tel) < 6 then
    return jsonb_build_object('ok', false, 'error', 'Escribí tu número de WhatsApp.');
  end if;
  if v_entrega = 'delivery' and length(v_dir) < 4 then
    return jsonb_build_object('ok', false, 'error', 'Escribí la dirección de entrega.');
  end if;

  for x in select * from jsonb_array_elements(coalesce(p_items, '[]'::jsonb)) loop
    select pp into p
    from jsonb_array_elements(v_shop.platos) pp
    where pp->>'id' = x->>'platoId'
    limit 1;
    if p is null then continue; end if;
    v_cant := least(greatest(coalesce((x->>'cantidad')::numeric, 0), 0), 50);
    if v_cant <= 0 then continue; end if;
    v_peso := coalesce((p->>'porPeso')::boolean, false);
    v_precio := case when v_peso then coalesce((p->>'precioKg')::numeric, 0)
                     else coalesce((p->>'precio')::numeric, 0) end;
    if v_precio <= 0 then continue; end if;
    v_total := v_total + round(v_precio * v_cant, 2);
    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'platoId', p->>'id', 'nombre', p->>'nombre',
      'cantidad', v_cant, 'porPeso', v_peso, 'precio', v_precio
    ));
  end loop;

  if jsonb_array_length(v_items) = 0 then
    return jsonb_build_object('ok', false, 'error', 'Elegí al menos un plato.');
  end if;

  select count(*) into v_pend from rotis_pedidos
  where shop_id = v_shop.id and cliente_tel = v_tel and estado = 'pendiente';
  if v_pend >= 2 then
    return jsonb_build_object('ok', false, 'error', 'Ya tenés pedidos sin confirmar. Esperá a que la rotisería responda.');
  end if;

  insert into rotis_pedidos (shop_id, cliente_nombre, cliente_tel, cliente_dir, entrega, forma_pago, notas, items, total)
  values (v_shop.id, v_nombre, v_tel, v_dir, v_entrega, v_pago, left(coalesce(p_notas, ''), 200), v_items, v_total)
  returning id into v_id;

  return jsonb_build_object('ok', true, 'pedido', v_id, 'total', v_total);
end $$;

-- Pedidos nuevos para que la app los importe.
create or replace function public.rotis_pedidos_pendientes(p_slug text, p_secret text)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare v_id uuid := _rotis_shop_por_secreto(p_slug, p_secret); v jsonb;
begin
  if v_id is null then return jsonb_build_object('ok', false, 'error', 'Clave inválida'); end if;
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', id, 'cliente_nombre', cliente_nombre, 'cliente_tel', cliente_tel,
      'cliente_dir', cliente_dir, 'entrega', entrega, 'forma_pago', forma_pago,
      'notas', notas, 'items', items, 'total', total, 'creado', creado
    ) order by creado), '[]'::jsonb)
    into v
    from rotis_pedidos
    where shop_id = v_id and estado = 'pendiente';
  return jsonb_build_object('ok', true, 'pedidos', v);
end $$;

-- Marcar pedidos como ya importados.
create or replace function public.rotis_marcar_pedidos(p_slug text, p_secret text, p_ids jsonb)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare v_id uuid := _rotis_shop_por_secreto(p_slug, p_secret); v_n int;
begin
  if v_id is null then return jsonb_build_object('ok', false, 'error', 'Clave inválida'); end if;
  update rotis_pedidos set estado = 'importado'
  where shop_id = v_id and estado = 'pendiente'
    and id in (select (x)::uuid from jsonb_array_elements_text(coalesce(p_ids, '[]'::jsonb)) x);
  get diagnostics v_n = row_count;
  delete from rotis_pedidos
  where shop_id = v_id and estado in ('importado', 'cancelado', 'confirmado')
    and creado < now() - interval '60 days';
  return jsonb_build_object('ok', true, 'marcados', v_n);
end $$;

-- Aceptar un pedido desde la app.
create or replace function public.rotis_confirmar_pedido(p_slug text, p_secret text, p_id uuid)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare v_id uuid := _rotis_shop_por_secreto(p_slug, p_secret); v_n int;
begin
  if v_id is null then return jsonb_build_object('ok', false, 'error', 'Clave inválida'); end if;
  update rotis_pedidos set estado = 'confirmado'
  where id = p_id and shop_id = v_id and estado in ('pendiente', 'importado');
  get diagnostics v_n = row_count;
  if v_n = 0 then return jsonb_build_object('ok', false, 'error', 'El pedido no existe o ya estaba confirmado.'); end if;
  return jsonb_build_object('ok', true);
end $$;

-- Rechazar un pedido desde la app.
create or replace function public.rotis_cancelar_pedido(p_slug text, p_secret text, p_id uuid)
returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare v_id uuid := _rotis_shop_por_secreto(p_slug, p_secret); v_n int;
begin
  if v_id is null then return jsonb_build_object('ok', false, 'error', 'Clave inválida'); end if;
  update rotis_pedidos set estado = 'cancelado'
  where id = p_id and shop_id = v_id and estado <> 'cancelado';
  get diagnostics v_n = row_count;
  if v_n = 0 then return jsonb_build_object('ok', false, 'error', 'El pedido no existe o ya estaba cancelado.'); end if;
  return jsonb_build_object('ok', true);
end $$;
