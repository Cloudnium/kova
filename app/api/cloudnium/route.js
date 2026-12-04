import { createClient } from '@supabase/supabase-js'
export const runtime = 'nodejs'
export const dynamic = 'force-dynamic'
// Entrega la configuración del script de anuncios de Cloudnium SOLO a administradores con sesión iniciada.
// La clave del sistema vive en variables del servidor (CLOUDNIUM_URL y CLOUDNIUM_KEY), nunca en el código público de la web.
const off = (status = 200) => Response.json({ enabled: false }, { status, headers: { 'Cache-Control': 'no-store' } })
export async function GET(req) {
  const url = (process.env.CLOUDNIUM_URL || '').trim().replace(/\/+$/, ''), key = (process.env.CLOUDNIUM_KEY || '').trim()
  if (!/^https?:\/\/[^\s]+$/.test(url) || !/^[a-f0-9]{64}$/.test(key)) return off()       // no configurado: la web funciona igual, sin anuncios
  const token = (req.headers.get('authorization') || '').replace('Bearer ', '')
  if (!token || !process.env.SUPABASE_SERVICE_ROLE_KEY) return off(403)
  const a = createClient(process.env.NEXT_PUBLIC_SUPABASE_URL, process.env.SUPABASE_SERVICE_ROLE_KEY)
  const { data } = await a.auth.getUser(token)
  if (!data?.user) return off(403)
  const { data: p } = await a.from('profiles').select('role,active').eq('id', data.user.id).single()
  if (p?.role !== 'administrador' || p?.active === false) return off(403)
  return Response.json({ enabled: true, src: url + '/api/public/widget.js', key }, { headers: { 'Cache-Control': 'no-store' } })
}
