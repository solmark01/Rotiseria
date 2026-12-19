# Página de pedidos online

Tus clientes piden desde una página web (sin códigos: nombre y WhatsApp) y el pedido llega a esta app para aceptarlo o rechazarlo.

## Cómo funciona

```
Cliente pide en pedir.html?b=rotiseria-buen-gusto
        │  (elige platos, deja nombre, WhatsApp, entrega y pago)
        ▼
Supabase (nube): guarda el pedido "pendiente"
        │
        ▼
La app lo trae sola y muestra "🌐 pedido web por confirmar"
        │
        ▼
Aceptás → se crea la orden en la app y se abre WhatsApp para avisarle
Rechazás → se cancela y se libera
```

- La app sigue funcionando sin internet: los pedidos web esperan en la nube.
- En la nube solo se guardan el menú publicado, el nombre/teléfono/dirección que deja el cliente y los pedidos. Nada de ventas, costos ni clientes.
- El total se recalcula en el servidor con los precios reales del menú: aunque alguien manipule la página, no puede pagar menos.

## Puesta en marcha (una sola vez)

1. **Nube**: `supabase/rotiseria_esquema.sql` en el SQL Editor del proyecto de Supabase.
2. **Conexión**: `nube.js` con la Project URL y la publishable key.
3. **Publicar los archivos** (`index.html`, `pedir.html`, `nube.js`, `sw.js`, ...) en GitHub Pages.
4. **Activar la página**: en la app → *Config → 🌐 Pedidos web → Crear mi página de pedidos*. Elegí la dirección, el nombre y el teléfono. La app sube tu menú.
5. **Compartir el link**: *Copiar link* o *Compartir por WhatsApp*.

## Uso diario

- Los pedidos nuevos aparecen en **Órdenes**, arriba, con el detalle y el total.
- **Aceptar** crea la orden (con cliente existente por teléfono o uno nuevo), suma puntos si está activado, y abre WhatsApp con el mensaje para el cliente.
- **Rechazar** cancela el pedido.
- Si cambiás platos o precios: *Config → Pedidos web → Actualizar*.
- Logo de la página: *Pedidos web → Logo → Poner*.

## Límites

- Aviso con la app cerrada: no hay notificaciones push sin un servidor extra; el pedido aparece al abrir la app.
- El WhatsApp de confirmación se abre con el mensaje listo; el envío automático requiere la API de WhatsApp Business.
- Un mismo teléfono no puede tener más de 2 pedidos sin confirmar.
- Plan gratis de Supabase: alcanza de sobra; el proyecto se pausa tras ~1 semana sin uso.
- Los pedidos ya aceptados/rechazados se borran de la nube a los 60 días.

## Archivos

- `pedir.html` — la página pública de pedidos.
- `nube.js` — dirección y clave del servidor.
- `supabase/rotiseria_esquema.sql` — tablas, permisos y funciones.
- `index.html` — la app (Config → Pedidos web, y el aviso en Órdenes).
