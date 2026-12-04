'use client'
import { useEffect } from 'react'
import { supabase } from './supabase'
// Muestra los anuncios de Cloudnium (cobros, actualizaciones, publicidad) dentro del panel, debajo de la barra superior.
// Solo se monta para administradores. Pausar o eliminar un anuncio en Cloudnium lo quita de aquí en unos segundos.
export default function CloudniumNotices() {
  useEffect(() => {
    let alive = true, tag = null
    ;(async () => {
      try {
        const { data } = await supabase.auth.getSession(), t = data.session?.access_token
        if (!t) return
        const c = await (await fetch('/api/cloudnium', { headers: { Authorization: 'Bearer ' + t }, cache: 'no-store' })).json()
        if (!alive || !c.enabled) return
        tag = document.createElement('script')
        tag.src = c.src; tag.async = true
        tag.setAttribute('data-key', c.key); tag.setAttribute('data-target', '#cloudnium-slot'); tag.setAttribute('data-receipts', 'true')
        document.body.appendChild(tag)
      } catch (e) {}      // si Cloudnium no responde, el sistema sigue funcionando normal
    })()
    return () => { alive = false; if (tag) tag.remove() }
  }, [])
  return <div id="cloudnium-slot" style={{ margin: '0 6px' }} />
}
