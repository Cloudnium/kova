-- =====================================================================
-- schema_v26_comision_tarjeta_combos.sql
--   1) COMISIÓN POR PAGO EN LÍNEA: si el cliente elige «Pagar en línea» (tarjeta / Yape / PagoEfectivo con Culqi) se suma una comisión
--      configurable en Admin > Configuración (claves card_fee_percent = % y card_fee_fixed = S/ fijo). Se cobra en el total del pedido y de Culqi.
--   2) CORRIGE el error al crear combos: «violates check constraint products_category_chk» (permite la categoría COMBOS).
-- Ejecuta en Supabase > SQL Editor (después de schema_v25). Es seguro repetirlo. No borra datos.
-- =====================================================================
alter table sales add column if not exists card_fee numeric(10,2) not null default 0;

alter table products drop constraint if exists products_category_chk;
alter table products add constraint products_category_chk check (category in
  ('AGUA','CERVEZA','DULCES','ENERGIZANTE','GASEOSA','JAGGER','JUGO','LICOR','RON','SNACK','TEQUILA','VINO','VODKA','WHISKY','CIGARRO','ENCENDEDOR','OTROS','COMBOS'));
update products set category = 'COMBOS' where kind = 'combo' and category is distinct from 'COMBOS';

create or replace function create_web_order(p_branch uuid, p_name text, p_phone text, p_notes text,
  p_items jsonb, p_pay_mode text, p_proof text, p_lat numeric, p_lng numeric, p_acc int default null, p_code text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_b branches; r record; v_prod products; v_have int; v_price numeric; v_tot numeric := 0; v_items jsonb := '[]'::jsonb; v_sale sales; v_q jsonb; v_fee numeric := 0;
  v_e jsonb; v_disc numeric := 0; v_dcode text; v_cf numeric := 0;
begin
  select * into v_b from branches where id = p_branch and coalesce(active, true) and coalesce(web_enabled, true);
  if v_b.id is null then raise exception 'La sede seleccionada no recibe pedidos web'; end if;
  if length(trim(coalesce(p_name, ''))) < 2 or length(p_name) > 80 then raise exception 'Escribe tu nombre'; end if;
  if coalesce(p_phone, '') !~ '^[0-9+ ]{6,20}$' then raise exception 'Escribe un celular válido'; end if;
  if p_lat is null or p_lng is null or p_lat not between -90 and 90 or p_lng not between -180 and 180 or (p_lat = 0 and p_lng = 0) then
    raise exception 'Comparte tu ubicación con el botón «Usar mi ubicación» para poder llevarte el pedido'; end if;
  -- 'culqi' solo lo puede usar create_culqi_order (marca app.culqi_order): así el pedido nace ya como pago en línea y NO suena el aviso hasta que Culqi confirme el pago
  if p_pay_mode not in ('contra_entrega', 'pagar_ahora') and not (p_pay_mode = 'culqi' and coalesce(current_setting('app.culqi_order', true), '') = '1') then raise exception 'Elige una forma de pago'; end if;
  if p_pay_mode = 'pagar_ahora' and (p_proof is null or p_proof !~ '^[A-Za-z0-9._-]{5,120}$') then raise exception 'Adjunta la foto de tu pago'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 60 then raise exception 'Tu carrito está vacío'; end if;
  if (select count(*) from sales where source = 'web' and phone = trim(p_phone) and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'Has enviado muchos pedidos seguidos. Intenta de nuevo en un rato o escríbenos por WhatsApp'; end if;

  for r in select (x->>'id')::uuid as id, sum((x->>'qty')::int) as qty from jsonb_array_elements(p_items) x group by 1 order by 1 loop
    if r.qty <= 0 or r.qty > 99 then raise exception 'Cantidad no válida'; end if;
    select * into v_prod from products where id = r.id and active;
    if v_prod.id is null then raise exception 'Un producto del carrito ya no está disponible'; end if;
    v_have := avail_stock(p_branch, v_prod);
    if v_have < r.qty then raise exception 'Solo quedan % unidad(es) de "%" en esta sede', v_have, v_prod.name; end if;
    v_price := eff_price(v_prod);
    v_items := v_items || jsonb_build_object('id', v_prod.id, 'name', v_prod.name, 'price', v_price, 'qty', r.qty);
    v_tot := v_tot + v_price * r.qty;
  end loop;

  v_q := delivery_quote(p_branch, p_lat, p_lng); v_fee := (v_q->>'fee')::numeric;
  if not (v_q->>'ok')::boolean then
    raise exception 'Estás a % km de la tienda y el delivery llega hasta % km. Escríbenos por WhatsApp para coordinar tu pedido', v_q->>'km', v_q->>'max_km'; end if;

  -- CÓDIGO DE DESCUENTO: lo valida y calcula el servidor (bloquea el código para que dos pedidos no lo usen a la vez)
  if nullif(trim(coalesce(p_code, '')), '') is not null then
    v_e := discount_eval(p_code, p_branch, v_tot, v_fee, p_phone, true);
    if not (v_e->>'ok')::boolean then raise exception '%', v_e->>'error'; end if;
    v_disc := (v_e->>'discount')::numeric; v_dcode := v_e->>'code';
  end if;

  -- COMISIÓN POR PAGO EN LÍNEA (tarjeta/Yape/PagoEfectivo con Culqi): % y monto fijo configurables en Admin > Configuración.
  -- Se calcula sobre (productos + delivery - descuento) y solo cuando el cliente elige «Pagar en línea».
  if p_pay_mode = 'culqi' then
    v_cf := round(greatest(v_tot + v_fee - v_disc, 0) * cfg_num('card_fee_percent', 0) / 100 + cfg_num('card_fee_fixed', 0), 2);
  end if;

  insert into sales(branch_id, total, subtotal, delivery_fee, delivery_km, discount_code, code_discount, card_fee, payment, voucher, customer_name, phone, address, notes, geo_lat, geo_lng, geo_acc, source, status, paid, pay_mode, pay_status, pay_updated_at, payment_proof, order_number, items)
  values (p_branch, v_tot + v_fee - v_disc + v_cf, v_tot, v_fee, (v_q->>'km')::numeric, v_dcode, v_disc, v_cf, case p_pay_mode when 'pagar_ahora' then 'Yape' when 'culqi' then 'Tarjeta' else 'Efectivo' end, 'Nota de Venta', trim(p_name), trim(p_phone),
    null, nullif(left(trim(coalesce(p_notes, '')), 300), ''), round(p_lat, 6), round(p_lng, 6), least(greatest(p_acc, 0), 100000), 'web', 'pendiente', false, p_pay_mode,
    case when p_pay_mode = 'culqi' then 'pendiente' end, case when p_pay_mode = 'culqi' then now() end,
    case p_pay_mode when 'pagar_ahora' then p_proof end, next_doc(p_branch, 'PW'), v_items) returning * into v_sale;

  if v_dcode is not null then
    insert into discount_redemptions(code_id, code, sale_id, order_number, customer_name, phone, branch_id, discount)
    values ((v_e->>'id')::uuid, v_dcode, v_sale.id, v_sale.order_number, v_sale.customer_name, v_sale.phone, p_branch, v_disc);
  end if;

  return jsonb_build_object('id', v_sale.id, 'order_number', v_sale.order_number, 'total', v_sale.total, 'subtotal', v_sale.subtotal, 'delivery_fee', v_sale.delivery_fee, 'delivery_km', v_sale.delivery_km,
    'discount_code', v_sale.discount_code, 'code_discount', v_sale.code_discount, 'card_fee', v_sale.card_fee, 'items', v_sale.items, 'created_at', v_sale.created_at,
    'customer_name', v_sale.customer_name, 'phone', v_sale.phone, 'address', v_sale.address, 'notes', v_sale.notes, 'pay_mode', v_sale.pay_mode,
    'geo_lat', v_sale.geo_lat, 'geo_lng', v_sale.geo_lng, 'geo_acc', v_sale.geo_acc,
    'branch', jsonb_build_object('name', v_b.name, 'address', v_b.address, 'city', v_b.city, 'phone', v_b.phone));
end $$;

revoke all on function create_web_order(uuid, text, text, text, jsonb, text, text, numeric, numeric, int, text) from public;
grant execute on function create_web_order(uuid, text, text, text, jsonb, text, text, numeric, numeric, int, text) to anon, authenticated;
