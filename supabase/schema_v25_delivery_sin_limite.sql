-- =====================================================================
-- schema_v25_delivery_sin_limite.sql · DELIVERY SIN LÍMITE DE KM Y SIN AJUSTE POR CALLES
-- Ejecuta en Supabase > SQL Editor (después de schema_v24). Es seguro repetirlo. No borra datos.
-- El costo es: costo base (hasta N km incluidos) + cada km adicional (o fracción). Se cambian en Admin > Configuración:
--   delivery_base · delivery_base_km · delivery_extra_per_km
-- Ya no hay distancia máxima (nunca se rechaza un pedido por lejos) ni multiplicador por calles.
-- =====================================================================
create or replace function delivery_quote(p_branch uuid, p_lat numeric, p_lng numeric) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare o_lat float8; o_lng float8; a float8; v_km numeric; v_fee numeric;
  v_base numeric := cfg_num('delivery_base', 3); v_base_km numeric := cfg_num('delivery_base_km', 2); v_per numeric := cfg_num('delivery_extra_per_km', 1.5);
begin
  select coalesce(geo_lat, -12.0194788), coalesce(geo_lng, -76.877243) into o_lat, o_lng from branches where id = p_branch;
  if o_lat is null then o_lat := -12.0194788; o_lng := -76.877243; end if;
  a := power(sin(radians(p_lat::float8 - o_lat) / 2), 2) + cos(radians(o_lat)) * cos(radians(p_lat::float8)) * power(sin(radians(p_lng::float8 - o_lng) / 2), 2);
  v_km := round((6371.0088 * 2 * asin(least(1, sqrt(a))))::numeric, 2);
  v_fee := v_base + case when v_km > v_base_km then ceil(v_km - v_base_km) * v_per else 0 end;
  return jsonb_build_object('km', v_km, 'fee', v_fee, 'base', v_base, 'base_km', v_base_km, 'per_km', v_per, 'max_km', null, 'ok', true);
end $$;
grant execute on function delivery_quote(uuid, numeric, numeric) to anon, authenticated, service_role;
