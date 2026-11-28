-- =====================================================================
-- schema_v24_pos_delivery.sql · DELIVERY MANUAL EN VENTAS (punto de venta)
-- Ejecuta en Supabase > SQL Editor (después de schema_v23). Es seguro repetirlo. No borra datos.
-- En Ventas puedes escribir un monto de delivery (por defecto S/ 0 = no se cobra). Se suma al total, se guarda en sales.delivery_fee
-- y sale en el ticket. El descuento % se aplica solo a los productos, no al delivery.
-- =====================================================================

drop function if exists create_pos_sale(uuid, uuid, jsonb, text, text, uuid, text, text, text, numeric);
create or replace function create_pos_sale(p_branch uuid, p_cash uuid, p_items jsonb, p_voucher text, p_payment text,
  p_customer_id uuid, p_customer_name text, p_phone text, p_doc text, p_discount numeric default 0, p_delivery numeric default 0)
returns sales language plpgsql security definer set search_path = public as $$
declare v_me profiles; v_box cash_registers; r record; v_prod products; v_sub numeric := 0; v_tot numeric; v_price numeric; v_parts jsonb;
  v_items jsonb := '[]'::jsonb; v_sale sales; v_pre text; v_disc numeric; v_it jsonb; v_fee numeric := round(coalesce(p_delivery, 0), 2);
begin
  select * into v_me from profiles where id = auth.uid() and coalesce(active, true);
  if v_me.id is null then raise exception 'Sesión no válida'; end if;
  if not can_branch(p_branch) then raise exception 'No tienes acceso a esta sede'; end if;
  select * into v_box from cash_registers where id = p_cash and branch_id = p_branch and status = 'abierta' and user_email = v_me.email;
  if v_box.id is null then raise exception 'Debes abrir tu caja en esta sede para vender'; end if;
  v_pre := doc_prefix(p_voucher);
  if v_pre is null then raise exception 'Tipo de comprobante no válido'; end if;
  if p_payment not in ('Efectivo','Yape','Tarjeta','Transferencia') then raise exception 'Método de pago no válido'; end if;
  if p_voucher = 'Factura' and coalesce(p_doc, '') !~ '^[0-9]{11}$' then raise exception 'La factura requiere un RUC de 11 dígitos'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then raise exception 'El carrito está vacío'; end if;
  v_disc := least(greatest(coalesce(p_discount, 0), 0), 100);
  if v_fee < 0 or v_fee > 999.99 then raise exception 'El delivery debe estar entre S/ 0 y S/ 999.99'; end if;

  for r in select (x->>'id')::uuid as id, sum((x->>'qty')::int) as qty from jsonb_array_elements(p_items) x group by 1 order by 1 loop
    if r.qty <= 0 then raise exception 'Cantidad no válida'; end if;
    select * into v_prod from products where id = r.id and active;
    if v_prod.id is null then raise exception 'Un producto del carrito ya no está disponible'; end if;
    v_price := eff_price(v_prod);
    v_parts := take_stock(p_branch, v_prod, r.qty::int, 'Venta POS', v_me.email);
    v_it := jsonb_build_object('id', v_prod.id, 'name', v_prod.name, 'price', v_price, 'qty', r.qty);
    if v_price < v_prod.price then v_it := v_it || jsonb_build_object('regular_price', v_prod.price); end if;
    if v_parts is not null then v_it := v_it || jsonb_build_object('parts', v_parts); end if;
    v_items := v_items || v_it;
    v_sub := v_sub + v_price * r.qty;
  end loop;
  v_tot := round(v_sub * (1 - v_disc / 100), 2) + v_fee;      -- el descuento % es solo sobre productos; el delivery manual se suma aparte

  insert into sales(branch_id, cash_id, cash_name, seller_name, total, subtotal, delivery_fee, discount, payment, voucher, number, customer_id, customer_name,
    phone, customer_doc, source, status, paid, paid_at, items)
  values (p_branch, v_box.id, v_box.name, coalesce(nullif(v_me.name, ''), split_part(v_me.email, '@', 1)), v_tot, v_sub, v_fee, v_disc, p_payment, p_voucher,
    next_doc(p_branch, v_pre), p_customer_id, coalesce(nullif(trim(p_customer_name), ''), 'Cliente Varios'), nullif(trim(p_phone), ''),
    nullif(trim(p_doc), ''), 'pos', 'completado', true, now(), v_items) returning * into v_sale;
  insert into audit_log(user_email, action, detail, branch_id) values (v_me.email, 'Venta registrada', v_sale.number || ' · S/ ' || v_tot || case when v_fee > 0 then ' (delivery S/ ' || v_fee || ')' else '' end, p_branch);
  return v_sale;
end $$;

revoke all on function create_pos_sale(uuid, uuid, jsonb, text, text, uuid, text, text, text, numeric, numeric) from public, anon;
grant execute on function create_pos_sale(uuid, uuid, jsonb, text, text, uuid, text, text, text, numeric, numeric) to authenticated;
