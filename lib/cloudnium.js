'use client'
// Anuncios del proveedor (Cloudnium) + usuarios en línea.
// - Muestra en /admin los avisos/cobros/mantenimiento que se envían desde el panel de control.
// - Avisa al panel cada 30 s que este usuario está usando el sistema (para el contador "en vivo").
// Es un componente normal de React (sin cargar scripts externos) y NUNCA lanza errores: si algo falla, el sistema sigue igual.
// Los valores por defecto ya traen el panel y la clave de este sistema; se pueden cambiar con las variables
// NEXT_PUBLIC_CLOUDNIUM_URL y NEXT_PUBLIC_CLOUDNIUM_KEY. Para desactivarlo: NEXT_PUBLIC_CLOUDNIUM_OFF=1
import { useEffect, useRef, useState } from 'react'
import { useApp } from './branch'

const API = (process.env.NEXT_PUBLIC_CLOUDNIUM_URL || 'https://cloudniumcompany.vercel.app').replace(/\/$/, '')
const KEY = process.env.NEXT_PUBLIC_CLOUDNIUM_KEY || '807a7eaa4257411083bb1368a5d77abf12780fc1962248808b9df60fa60143f4'
const OFF = process.env.NEXT_PUBLIC_CLOUDNIUM_OFF === '1'
// [fondo, texto, borde, color del tipo]
const COL = { info: ['#e8f1ff', '#1e3a8a', '#9ec0ff', '#2563eb'], warning: ['#fff6df', '#78350f', '#efc96a', '#d97706'], danger: ['#ffeaea', '#7f1d1d', '#f1a39c', '#dc2626'], success: ['#e7f8ee', '#14532d', '#8fd6ad', '#16a34a'] }
const KIND = { aviso: 'Aviso', cobro: 'Cobro', publicidad: 'Publicidad', mantenimiento: 'Mantenimiento' }
const safe = u => (/^https?:\/\//i.test(u || '') ? u : '')
const dismissed = id => { try { return localStorage.getItem('cn_dis_' + id) === '1' } catch (e) { return false } }
const post = (path, body) => { try { return fetch(API + path, { method: 'POST', headers: { 'Content-Type': 'application/json' }, keepalive: true, body: JSON.stringify({ key: KEY, ...body }) }).catch(() => {}) } catch (e) {} }
const diag = (patch) => { try { window.__cloudnium = { ...(window.__cloudnium || {}), ...patch } } catch (e) {} }  // para depurar: escribe window.__cloudnium en la consola

// Identificador por navegador/dispositivo: varias pestañas del mismo equipo cuentan 1; dos equipos distintos (aunque usen la misma cuenta) cuentan 2
const fresh = () => 'd' + Math.random().toString(36).slice(2, 12) + Date.now().toString(36)
let mem = ''
function sessionId() {
  try {
    let s = localStorage.getItem('cn_did')
    if (!s) { s = fresh(); localStorage.setItem('cn_did', s) }
    return s
  } catch (e) { return mem || (mem = fresh()) }
}

export default function CloudniumAnuncios() {
  const app = useApp()
  const [list, setList] = useState([]), [rcp, setRcp] = useState([]), [gone, setGone] = useState({}), [showR, setShowR] = useState(false)
  const seen = useRef({}), who = useRef({ label: '', role: '', place: '' })
  const name = app.prof?.name || app.user?.email?.split('@')[0] || ''
  who.current = { label: name, role: app.prof?.role || '', place: app.branchId === 'all' ? 'Todas las sedes' : (app.branch?.name || '') }

  // anuncios (y recibos): al abrir, cada 2 min y al volver a la pestaña
  useEffect(() => {
    if (OFF || !KEY) return
    let alive = true
    const load = async () => {
      try {
        const r = await fetch(API + '/api/public/announcements?receipts=1&key=' + encodeURIComponent(KEY), { cache: 'no-store' })
        const d = await r.json().catch(() => null)
        if (!alive) return
        if (!r.ok || !d) { diag({ ann: 'error ' + r.status + ' ' + (d?.error || '') }); return console.warn('[Cloudnium] No se pudieron leer los anuncios:', r.status, d?.error || '') }
        diag({ ann: 'ok', count: (d.announcements || []).length, at: new Date().toISOString() })
        setList(d.announcements || []); setRcp(d.receipts || [])
      } catch (e) { diag({ ann: 'sin conexión: ' + e.message }); console.warn('[Cloudnium] Sin conexión con el panel:', e.message) }
    }
    load()
    const i = setInterval(load, 120000), vis = () => { if (!document.hidden) load() }
    document.addEventListener('visibilitychange', vis)
    return () => { alive = false; clearInterval(i); document.removeEventListener('visibilitychange', vis) }
  }, [])

  // usuarios en línea: latido cada 30 s mientras la pestaña esté visible; al cerrar se avisa que se fue
  useEffect(() => {
    if (OFF || !KEY) return
    const sid = sessionId()
    const beat = (ev) => { if (!ev && document.hidden) return; post('/api/public/ping', { sessionId: sid, event: ev || 'ping', ...who.current }) }
    beat(); const i = setInterval(() => beat(), 30000)
    const vis = () => { if (!document.hidden) beat() }, bye = () => beat('leave')
    document.addEventListener('visibilitychange', vis); window.addEventListener('pagehide', bye)
    return () => { clearInterval(i); document.removeEventListener('visibilitychange', vis); window.removeEventListener('pagehide', bye) }
  }, [])
  // en cuanto se conoce el usuario (o cambia de sede) se actualiza su nombre en el panel
  useEffect(() => { if (!OFF && KEY && name) post('/api/public/ping', { sessionId: sessionId(), event: 'ping', ...who.current }) }, [name, app.branchId, app.prof?.role])

  const vis = list.filter(a => !gone[a.id] && !dismissed(a.id))
  useEffect(() => { vis.forEach(a => { if (!seen.current[a.id]) { seen.current[a.id] = 1; post('/api/public/events', { announcementId: a.id, event: 'view' }) } }) }, [vis.map(a => a.id).join()])
  const close = a => { if (a.dismissible) { try { localStorage.setItem('cn_dis_' + a.id, '1') } catch (e) {} } setGone(g => ({ ...g, [a.id]: 1 })); post('/api/public/events', { announcementId: a.id, event: 'dismiss' }) }

  const text = t => String(t || '').split('\n').map((l, i) => <span key={i}>{i > 0 && <br />}{l}</span>)
  const btn = (a, c) => safe(a.linkUrl) && <a href={safe(a.linkUrl)} target="_blank" rel="noopener noreferrer" onClick={() => close(a)} style={{ background: c[3], color: '#fff', padding: '6px 12px', borderRadius: 8, fontWeight: 600, fontSize: 13, textDecoration: 'none', whiteSpace: 'nowrap' }}>{a.linkLabel || 'Ver más'}</a>
  const tag = (a, c) => <span style={{ background: c[3], color: '#fff', fontSize: 11, fontWeight: 700, textTransform: 'uppercase', letterSpacing: '.04em', padding: '2px 8px', borderRadius: 99, whiteSpace: 'nowrap' }}>{KIND[a.kind] || 'Aviso'}</span>

  if (OFF || !KEY) return null
  const bars = vis.filter(a => a.display !== 'modal'), modal = vis.find(a => a.display === 'modal')
  return <>
    {bars.map(a => { const c = COL[a.level] || COL.info; return <div key={a.id} role="alert" style={{ display: 'flex', alignItems: 'center', gap: 12, flexWrap: 'wrap', padding: '10px 16px', margin: '0 0 12px', border: '1px solid ' + c[2], borderRadius: 14, background: c[0], color: c[1], fontSize: 14, lineHeight: 1.4 }}>
      {tag(a, c)}<div style={{ flex: 1, minWidth: 200 }}><b>{a.title}</b>{a.body ? ' — ' : ''}{text(a.body)}</div>{btn(a, c)}
      {a.dismissible && <button onClick={() => close(a)} aria-label="Cerrar" style={{ background: 'none', border: 0, cursor: 'pointer', fontSize: 22, lineHeight: 1, color: 'inherit', opacity: .7 }}>×</button>}</div> })}
    {rcp.length > 0 && <button onClick={() => setShowR(true)} style={{ position: 'fixed', left: 16, bottom: 16, zIndex: 900, background: '#0f172a', color: '#fff', border: 0, borderRadius: 99, padding: '10px 16px', fontSize: 14, fontWeight: 600, cursor: 'pointer', boxShadow: '0 6px 20px rgba(0,0,0,.3)' }}>Mis recibos</button>}
    {modal && (() => { const a = modal, c = COL[a.level] || COL.info; return <div style={{ position: 'fixed', inset: 0, background: 'rgba(0,0,0,.5)', zIndex: 2000, display: 'flex', alignItems: 'center', justifyContent: 'center', padding: 16 }}>
      <div style={{ background: '#fff', color: '#111827', borderRadius: 16, maxWidth: 460, width: '100%', overflow: 'hidden', boxShadow: '0 20px 60px rgba(0,0,0,.35)' }}>
        <div style={{ background: c[0], padding: '16px 20px', display: 'flex', alignItems: 'center', gap: 10 }}>{tag(a, c)}<h3 style={{ margin: 0, fontSize: 18 }}>{a.title}</h3></div>
        <div style={{ padding: '10px 20px', fontSize: 15, lineHeight: 1.55, color: '#374151' }}>{text(a.body)}</div>
        <div style={{ padding: '10px 20px 20px', display: 'flex', gap: 10, justifyContent: 'flex-end', flexWrap: 'wrap' }}>{btn(a, c)}<button onClick={() => close(a)} style={{ border: '1px solid #d1d5db', background: '#fff', borderRadius: 8, padding: '8px 14px', fontWeight: 600, cursor: 'pointer' }}>Entendido</button></div></div></div> })()}
    {showR && <div onClick={() => setShowR(false)} style={{ position: 'fixed', inset: 0, background: 'rgba(0,0,0,.5)', zIndex: 2000, display: 'flex', alignItems: 'center', justifyContent: 'center', padding: 16 }}>
      <div onClick={e => e.stopPropagation()} style={{ background: '#fff', color: '#111827', borderRadius: 16, maxWidth: 460, width: '100%', padding: 20, maxHeight: '80vh', overflow: 'auto' }}>
        <h3 style={{ margin: '0 0 10px' }}>Mis recibos</h3>
        {rcp.map(r => <div key={r.id} style={{ display: 'flex', justifyContent: 'space-between', gap: 10, padding: '10px 0', borderTop: '1px solid #eef0f2', fontSize: 14 }}>
          <div>{r.code}<small style={{ display: 'block', color: '#6b7280' }}>{r.period} · {r.currency === 'USD' ? 'US$ ' : 'S/ '}{Number(r.amount).toFixed(2)} · {r.status}</small></div>
          <a href={API + '/api/public/receipts/' + r.id + '?key=' + encodeURIComponent(KEY)} target="_blank" rel="noopener noreferrer" style={{ color: '#2563eb', fontWeight: 600, textDecoration: 'none' }}>PDF</a></div>)}
        <div style={{ textAlign: 'right', marginTop: 12 }}><button onClick={() => setShowR(false)} style={{ border: '1px solid #d1d5db', background: '#fff', borderRadius: 8, padding: '8px 14px', fontWeight: 600, cursor: 'pointer' }}>Cerrar</button></div></div></div>}
  </>
}
