# Tag Navigator (para Aseprite 1.3+)

[Español](#español) | [English](#english)

---

## Español

Navegador jerárquico en árbol para **Tags anidados** en **Aseprite 1.3+**. Ideal para sprites con cientos de frames y múltiples animaciones agrupadas (por ejemplo un Tag padre `Walk` que contiene los sub-tags `Up`, `Up Right`, `Right`, `Down Right`, `Down`).

### ¿Qué hace?
- Detecta automáticamente relaciones **padre / hijo** entre Tags superpuestos en tu Timeline.
- **Modo híbrido árbol + carpetas:**
  - Despliega sub-tags ahí mismo en árbol (`▶/▼`) sin perder de vista el resto de animaciones.
  - Haz doble clic (o usa el botón de entrar) para aislar una sección con barra de ruta clicable (`< Regresar`).
- **Salto directo al primer frame del Tag** respetando la capa activa actual.
- Soporta zoom de interfaz (`Ctrl + Rueda del ratón`) y recuerda posición y tamaño de ventana.

### Tutorial paso a paso (Cómo usarlo)
1. **Instalación:**
   - Descarga `TagNavigator.lua`.
   - En Aseprite ve a `File > Scripts > Open Scripts Folder` y coloca el archivo ahí.
   - Haz clic en `File > Scripts > Rescan Scripts Folder`.
2. **Asigna un atajo (recomendado):**
   - Ve a `Edit > Keyboard Shortcuts`, busca `TagNavigator` y asígnale una tecla rápida (ej. `Shift+F2`). Volver a pulsarla cierra el panel guardando su estado.
3. **Crea Tags jerárquicos en tu Timeline:**
   - Crea un Tag amplio para la acción completa (ej. `Walk` del frame 1 al 40) y Tags más cortos dentro para cada dirección o variante (ej. `Up` 1–8, `Right` 9–16, etc.).
4. **Navega en 1 clic:**
   - Haz clic en cualquier Tag de la lista para saltar de inmediato a su primer frame sin perder tu capa activa.
   - Usa `Ctrl + Rueda del ratón` para hacer la lista tan compacta o grande como prefieras.

## Otros scripts de esta colección (Aseprite 1.3+)

- **[paperdoll-browser](https://github.com/Pualpls/paperdoll-browser)** — Navegador jerárquico de prendas, cabello y capas con miniaturas en vivo para Aseprite 1.3+.
- **[sheet-grid-editor](https://github.com/Pualpls/sheet-grid-editor)** — Editor en cuadrícula por Tags estilo Pyxel Edit, recorte visual X/Y con zoom, herramientas de dibujo/selección y playback en vivo para Aseprite 1.3+.
- **[8dir-turntable](https://github.com/Pualpls/8dir-turntable)** — Comparador de perspectivas en 8 direcciones, giro de pose (turntable) y exportación GIF con espejo automático para Aseprite 1.3+.

## Comunidad Latina de Pixel Art (Discord)

¿Haces pixel art, animaciones o videojuegos 2D? Únete a la **Comunidad Latina de Pixel Art** en Discord para compartir avances, pedir feedback, resolver dudas de Aseprite y conectar con otros artistas:

👉 **Únete aquí:** https://discord.gg/8zXN2X75T


## Actualizaciones (`v1.0.0`)

Para enterarte automáticamente cuando salga una nueva versión sin que el script ejecute comandos externos, haz clic en **`Watch` → `Custom` → marca `Releases`** en la parte superior de este repositorio.

## Autor y contacto

- **Portafolio:** [GoblinDl Portfolio](https://pualpls.github.io/goblind/)
- **X (Twitter):** [@GoblinDl](https://x.com/GoblinDl)
- **Reportar errores o sugerencias:** Abre un Issue en este repositorio.


---

## English

Hierarchical tree navigator for **nested Timeline Tags** in **Aseprite 1.3+**. Built for large multi-animation sprites (for example, a parent `Walk` tag containing directional child tags like `Up`, `Up Right`, `Right`, `Down Right`, `Down`).

### Features
- Automatically builds a **parent / child tree** from nested Aseprite Tags.
- **Hybrid inline tree + folder drill-down:**
  - Expand child tags inline (`▶/▼`) while keeping full overview.
  - Double-click to isolate a group with clickable breadcrumbs (`< Back`).
- **1-click frame jump** to the start of any Tag while preserving your currently active layer.
- Smooth UI zoom (`Ctrl + Mouse Wheel`) with persistent window bounds.

### Quick Tutorial
1. **Install:**
   - Download `TagNavigator.lua`.
   - In Aseprite, open `File > Scripts > Open Scripts Folder` and paste the `.lua` file there.
   - Run `File > Scripts > Rescan Scripts Folder`.
2. **Assign a shortcut (recommended):**
   - Open `Edit > Keyboard Shortcuts`, search for `TagNavigator`, and bind a hotkey (e.g. `Shift+F2`). Pressing it again toggles the window.
3. **Create nested Tags:**
   - Create an outer group Tag (e.g., `Walk` spanning frames 1–40) and inner child Tags for each direction or sub-action (e.g., `Up` 1–8, `Right` 9–16).
4. **Navigate effortlessly:**
   - Click any Tag to jump straight to its starting frame without losing your active layer.
   - Use `Ctrl + Mouse Wheel` to adjust UI scale.

## Related Aseprite Scripts

- **[paperdoll-browser](https://github.com/Pualpls/paperdoll-browser)** — Hierarchical outfit, hair & layer browser with live thumbnails and slot exclusivity for Aseprite 1.3+.
- **[sheet-grid-editor](https://github.com/Pualpls/sheet-grid-editor)** — Pyxel Edit-style cropped tag-grid editor, interactive visual X/Y cropper with zoom, drawing/selection tools & real-time playback for Aseprite 1.3+.
- **[8dir-turntable](https://github.com/Pualpls/8dir-turntable)** — 8-direction perspective comparator, pose turntable by frame index & auto-mirrored GIF preview/export for Aseprite 1.3+.

## Updates (`v1.0.0`)

To get notified automatically when a new version is released without the script running external commands, click **`Watch` → `Custom` → check `Releases`** at the top of this repository.

## Author & Contact

- **Portfolio:** [GoblinDl Portfolio](https://pualpls.github.io/goblind/)
- **X (Twitter):** [@GoblinDl](https://x.com/GoblinDl)
- **Bug reports & feature requests:** Please open an Issue in this repository.

