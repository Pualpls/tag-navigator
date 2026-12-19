-- Grupos_de_Frames.lua
-- Navegador hibrido de jerarquias de Tags para Aseprite 1.3+:
-- 1) Desplegar subetiquetas ahi mismo en arbol ([▶/▼]) sin perder de vista el resto
-- 2) Entrar/aislar una seccion ([⇥] o doble clic) con boton < Regresar y ruta clicable
-- 3) Salto directo al primer frame del Tag respetando la capa activa actual

-- Toggle (ej. Shift+F2): si ya esta abierto, guardar posicion/tamano/zoom, cerrarlo y salir
if _G.__GRUPOS_DE_FRAMES_DLG then
  if _G.__GRUPOS_DE_FRAMES_SAVE then
    pcall(_G.__GRUPOS_DE_FRAMES_SAVE)
  end
  local prev = _G.__GRUPOS_DE_FRAMES_DLG
  _G.__GRUPOS_DE_FRAMES_DLG = nil
  _G.__GRUPOS_DE_FRAMES_SAVE = nil
  pcall(function() prev:close() end)
  return
end

if not app.activeSprite then
  return app.alert("Abre un sprite primero.")
end

--------------------------------------------------------------------------------
-- Memoria persistente de Ventana (posicion, tamano y zoom en disco + sesion)
--------------------------------------------------------------------------------
local WIN_PREF_KEY = "grupos_frames"

local function toPlainTable(v)
  local t = type(v)
  if t ~= "table" and t ~= "userdata" then return v end
  local out = {}
  local ok = pcall(function()
    for k, val in pairs(v) do
      out[k] = toPlainTable(val)
    end
  end)
  return ok and out or {}
end

local function getWinPrefsPath()
  local ok, base = pcall(function() return app.fs.userConfigPath end)
  if ok and base and base ~= "" then
    return app.fs.joinPath(base, "paperdoll_windows.json")
  end
  return nil
end

local function loadAllWinPrefs()
  if type(_G.__PAPERDOLL_WIN_PREFS) == "table" then
    return _G.__PAPERDOLL_WIN_PREFS
  end
  local tbl = {}
  pcall(function()
    local path = getWinPrefsPath()
    if path and json and json.decode and app.fs.isFile(path) then
      local f = io.open(path, "r")
      if f then
        local raw = f:read("*a")
        f:close()
        if raw and raw ~= "" then
          tbl = toPlainTable(json.decode(raw))
        end
      end
    end
  end)
  _G.__PAPERDOLL_WIN_PREFS = tbl
  return tbl
end

local function loadWinPrefs(key)
  local all = loadAllWinPrefs()
  local p = all[key]
  return (type(p) == "table") and p or nil
end

local function saveWinPrefs(key, entry)
  if type(entry) ~= "table" then return end
  local all = loadAllWinPrefs()
  all[key] = entry
  _G.__PAPERDOLL_WIN_PREFS = all
  pcall(function()
    local path = getWinPrefsPath()
    if path and json and json.encode then
      local f = io.open(path, "w")
      if f then
        f:write(json.encode(all))
        f:close()
      end
    end
  end)
end

local function clampSavedBounds(x, y, w, h, minW, minH)
  if type(x) ~= "number" or type(y) ~= "number" or type(w) ~= "number" or type(h) ~= "number" then
    return nil
  end
  -- Permitir coordenadas negativas o mayores al monitor principal (soporte completo para "UI with multiple windows" y multi-monitor)
  if x < -16000 or x > 16000 or y < -16000 or y > 16000 then
    return nil
  end
  w = math.max(minW or 80, math.min(4000, math.floor(w + 0.5)))
  h = math.max(minH or 60, math.min(4000, math.floor(h + 0.5)))
  x = math.floor(x + 0.5)
  y = math.floor(y + 0.5)
  return Rectangle(x, y, w, h)
end

local savedWin = loadWinPrefs(WIN_PREF_KEY)
local lastValidBounds = savedWin and clampSavedBounds(savedWin.x, savedWin.y, savedWin.w, savedWin.h, 80, 60) or nil
local isReadyForBounds = false
local isClosing = false
local boundsTimer = nil
local boundsDirtyTicks = 0

--------------------------------------------------------------------------------
-- Estado
--------------------------------------------------------------------------------
local dlg = nil
local navStack = {}       -- { { tag=Tag, name=str, from=int, to=int, node=table, savedScroll=int }, ... }
local expandedNodes = {}  -- Tags desplegados inline: expandedNodes[tag] = true
local roots = {}
local allNodes = {}
local visibleRows = {}    -- { { node=table, inlineDepth=int, guides={col,...}, isLast=bool, parentColor=Color }, ... }

local scrollY = 0
local canvasW = 228
local canvasH = 260

local hoverZone = nil
local hoverNode = nil
local zoomNotice = nil
local lastSelectedTag = nil
local isJumpingFrame = false
local skipNextDblClick = false
local sbDragging = false
local sbDragOffsetY = 0
local breadcrumbZones = {}

local attachedSprite = nil
local spriteChangeListener = nil
local siteChangeListener = nil

-- Barra superior unica ultra-compacta (sin sub-barras que roben altura)
local TOOLBAR_H  = 20
local ROW_H      = 24
local ROW_GAP    = 3
local ROW_STEP   = ROW_H + ROW_GAP
local PAD_X      = 4
local SB_W       = 10
local BTN_SIDE_W = 20
local INDENT_W   = 12

local uiZoom = 1.0

local function applyZoom(z)
  uiZoom    = math.max(0.35, math.min(1.80, math.floor(z * 100 + 0.5) / 100))
  TOOLBAR_H = (uiZoom >= 0.65) and 20 or math.max(14, math.floor(20 * (uiZoom / 0.65) + 0.5))
  ROW_H     = math.max(9, math.floor(24 * uiZoom + 0.5))
  ROW_GAP   = (uiZoom < 0.58) and 1 or ((uiZoom < 0.82) and 2 or 3)
  ROW_STEP  = ROW_H + ROW_GAP
  PAD_X     = (uiZoom < 0.52) and 2 or ((uiZoom < 0.63) and 3 or 4)
  SB_W      = (uiZoom < 0.52) and 6 or ((uiZoom < 0.63) and 8 or 10)
  if uiZoom < 0.65 then
    BTN_SIDE_W = math.max(10, math.floor(26 * uiZoom + 0.5))
    INDENT_W   = math.max(6, math.floor(15 * uiZoom + 0.5))
  else
    BTN_SIDE_W = math.max(17, math.min(26, math.floor(21 * uiZoom + 0.5)))
    INDENT_W   = math.max(10, math.min(18, math.floor(13 * uiZoom + 0.5)))
  end
end

-- Iniciar con el zoom recordado (o 65% por defecto), permitiendo bajar hasta 35% con Ctrl + Scroll
applyZoom((savedWin and type(savedWin.uiZoom) == "number") and savedWin.uiZoom or 0.65)

local function stopBoundsTimer()
  if boundsTimer then
    local t = boundsTimer
    boundsTimer = nil
    pcall(function() t:stop() end)
  end
end

local function captureLiveBounds()
  if isClosing or not isReadyForBounds or not dlg then return false end
  local okB, b = pcall(function() return dlg.bounds end)
  if okB and b and b.width >= 80 and b.height >= 60 then
    if (not lastValidBounds)
       or b.x ~= lastValidBounds.x
       or b.y ~= lastValidBounds.y
       or b.width ~= lastValidBounds.width
       or b.height ~= lastValidBounds.height then
      lastValidBounds = Rectangle(b.x, b.y, b.width, b.height)
      return true
    end
  end
  return false
end

local function flushWindowPrefs()
  local entry = {
    uiZoom = uiZoom
  }
  if lastValidBounds then
    entry.x = lastValidBounds.x
    entry.y = lastValidBounds.y
    entry.w = lastValidBounds.width
    entry.h = lastValidBounds.height
  elseif savedWin then
    entry.x = savedWin.x
    entry.y = savedWin.y
    entry.w = savedWin.w
    entry.h = savedWin.h
  end
  saveWinPrefs(WIN_PREF_KEY, entry)

  local expCopy = {}
  for k, v in pairs(expandedNodes) do
    if v then expCopy[k] = true end
  end
  _G.__GRUPOS_DE_FRAMES_SESSION = {
    sprite = attachedSprite,
    expandedNodes = expCopy,
    scrollY = scrollY
  }
end

-- Llamado ANTES de dlg:close() (ej. Shift+F2), cuando ownDisplay aun sigue vivo
local function saveWindowStateBeforeClose()
  if isReadyForBounds and not isClosing then
    captureLiveBounds()
  end
  isClosing = true
  stopBoundsTimer()
  flushWindowPrefs()
end

--------------------------------------------------------------------------------
-- Paleta adaptada al tema y colores por nivel jerarquico
--------------------------------------------------------------------------------
local tc = {}

local LEVEL_COLORS = {
  Color{ r = 235, g = 168, b = 68,  a = 255 }, -- Nivel 1: Grupo raiz (Ambar)
  Color{ r = 88,  g = 166, b = 242, a = 255 }, -- Nivel 2: Subgrupo (Azul)
  Color{ r = 96,  g = 204, b = 142, a = 255 }, -- Nivel 3+: Sub-animacion (Verde)
  Color{ r = 198, g = 132, b = 238, a = 255 }, -- Nivel 4+: Violeta
}

local function clampByte(v)
  return math.max(0, math.min(255, math.floor(v + 0.5)))
end

local function mixColor(c1, c2, t)
  return Color{
    r = clampByte(c1.red   * (1 - t) + c2.red   * t),
    g = clampByte(c1.green * (1 - t) + c2.green * t),
    b = clampByte(c1.blue  * (1 - t) + c2.blue  * t),
    a = 255
  }
end

local function refreshTheme()
  local wf = Color{ r = 52, g = 52, b = 52, a = 255 }
  local tx = Color{ r = 230, g = 230, b = 230, a = 255 }
  pcall(function()
    if app.theme and app.theme.color then
      if app.theme.color.window_face then wf = app.theme.color.window_face end
      if app.theme.color.text then tx = app.theme.color.text end
    end
  end)

  local lum = (wf.red * 299 + wf.green * 587 + wf.blue * 114) / 1000
  if lum > 140 then
    tc.bg            = Color{ r = 232, g = 232, b = 235, a = 255 }
    tc.toolbar_bg    = Color{ r = 215, g = 215, b = 220, a = 255 }
    tc.info_bg       = Color{ r = 224, g = 224, b = 228, a = 255 }
    tc.border        = Color{ r = 172, g = 172, b = 180, a = 255 }
    tc.btn_bg        = Color{ r = 244, g = 244, b = 246, a = 255 }
    tc.btn_hover     = Color{ r = 255, g = 255, b = 255, a = 255 }
    tc.btn_disabled  = Color{ r = 222, g = 222, b = 226, a = 255 }
    tc.group_bg      = Color{ r = 246, g = 246, b = 250, a = 255 }
    tc.sub_bg        = Color{ r = 241, g = 243, b = 248, a = 255 }
    tc.group_hover   = Color{ r = 255, g = 255, b = 255, a = 255 }
    tc.group_border  = Color{ r = 176, g = 178, b = 188, a = 255 }
    tc.leaf_bg       = Color{ r = 235, g = 235, b = 239, a = 255 }
    tc.leaf_hover    = Color{ r = 248, g = 248, b = 252, a = 255 }
    tc.leaf_border   = Color{ r = 200, g = 200, b = 208, a = 255 }
    tc.pinned_bg     = Color{ r = 238, g = 243, b = 252, a = 255 }
    tc.active_border = Color{ r = 40,  g = 42,  b = 48,  a = 255 }
    tc.hint_color    = Color{ r = 55,  g = 128, b = 228, a = 255 }
    tc.text          = Color{ r = 28,  g = 28,  b = 32,  a = 255 }
    tc.text_dim      = Color{ r = 100, g = 102, b = 112, a = 255 }
    tc.text_disabled = Color{ r = 158, g = 158, b = 166, a = 255 }
    tc.sb_track      = Color{ r = 218, g = 218, b = 222, a = 255 }
    tc.sb_thumb      = Color{ r = 155, g = 158, b = 168, a = 255 }
    tc.sb_thumb_hov  = Color{ r = 125, g = 130, b = 142, a = 255 }
  else
    local r = clampByte(math.max(26, wf.red   - 14))
    local g = clampByte(math.max(26, wf.green - 14))
    local b = clampByte(math.max(28, wf.blue  - 14))
    tc.bg            = Color{ r = r, g = g, b = b, a = 255 }
    tc.toolbar_bg    = Color{ r = clampByte(r - 6),  g = clampByte(g - 6),  b = clampByte(b - 5),  a = 255 }
    tc.info_bg       = Color{ r = clampByte(r - 2),  g = clampByte(g - 2),  b = clampByte(b - 1),  a = 255 }
    tc.border        = Color{ r = clampByte(r + 26), g = clampByte(g + 26), b = clampByte(b + 30), a = 255 }
    tc.btn_bg        = Color{ r = clampByte(r + 14), g = clampByte(g + 14), b = clampByte(b + 16), a = 255 }
    tc.btn_hover     = Color{ r = clampByte(r + 28), g = clampByte(g + 30), b = clampByte(b + 36), a = 255 }
    tc.btn_disabled  = Color{ r = clampByte(r + 4),  g = clampByte(g + 4),  b = clampByte(b + 5),  a = 255 }
    tc.group_bg      = Color{ r = clampByte(r + 19), g = clampByte(g + 20), b = clampByte(b + 24), a = 255 }
    tc.sub_bg        = Color{ r = clampByte(r + 13), g = clampByte(g + 15), b = clampByte(b + 19), a = 255 }
    tc.group_hover   = Color{ r = clampByte(r + 31), g = clampByte(g + 34), b = clampByte(b + 42), a = 255 }
    tc.group_border  = Color{ r = clampByte(r + 38), g = clampByte(g + 40), b = clampByte(b + 46), a = 255 }
    tc.leaf_bg       = Color{ r = clampByte(r + 6),  g = clampByte(g + 6),  b = clampByte(b + 8),  a = 255 }
    tc.leaf_hover    = Color{ r = clampByte(r + 20), g = clampByte(g + 22), b = clampByte(b + 28), a = 255 }
    tc.leaf_border   = Color{ r = clampByte(r + 20), g = clampByte(g + 21), b = clampByte(b + 25), a = 255 }
    tc.pinned_bg     = Color{ r = clampByte(r + 22), g = clampByte(g + 26), b = clampByte(b + 34), a = 255 }
    tc.active_border = Color{ r = 235, g = 238, b = 245, a = 255 }
    tc.hint_color    = Color{ r = 105, g = 178, b = 255, a = 255 }
    tc.text          = Color{ r = math.max(220, tx.red), g = math.max(220, tx.green), b = math.max(220, tx.blue), a = 255 }
    tc.text_dim      = Color{ r = 152, g = 156, b = 166, a = 255 }
    tc.text_disabled = Color{ r = 96,  g = 98,  b = 106, a = 255 }
    tc.sb_track      = Color{ r = clampByte(r - 4),  g = clampByte(g - 4),  b = clampByte(b - 4),  a = 255 }
    tc.sb_thumb      = Color{ r = clampByte(r + 40), g = clampByte(g + 42), b = clampByte(b + 48), a = 255 }
    tc.sb_thumb_hov  = Color{ r = clampByte(r + 62), g = clampByte(g + 66), b = clampByte(b + 74), a = 255 }
  end
end

local function isDarkTagColor(c)
  if not c then return false end
  return ((c.red * 299 + c.green * 587 + c.blue * 114) / 1000) < 38
end

-- Devuelve SIEMPRE el color real que tiene el Tag en el Timeline de Aseprite (incluyendo negro)
local function getNodeColor(node)
  local ok, c = pcall(function() return node.tag.color end)
  if ok and c then
    if c.alpha == nil or c.alpha > 0 then
      return Color{ r = c.red, g = c.green, b = c.blue, a = 255 }
    end
  end
  return Color{ r = 0, g = 0, b = 0, a = 255 }
end

-- Para bordes/flechas/lineas guia sobre fondo oscuro: si el Tag es negro, usar gris visible
local function getReadableAccent(col)
  if isDarkTagColor(col) then
    return tc.text_dim
  end
  return col
end

--------------------------------------------------------------------------------
-- Construccion del arbol de Tags y filas visibles (hibrido inline + carpeta)
--------------------------------------------------------------------------------
local function assignDepth(list, depth, pathPrefix)
  for _, n in ipairs(list) do
    n.depth = depth
    local base = (pathPrefix and pathPrefix ~= "") and (pathPrefix .. "/" .. n.name) or n.name
    n.uid = base .. ":" .. tostring(n.from) .. "-" .. tostring(n.to)
    assignDepth(n.children, depth + 1, n.uid)
  end
end

local function buildTagTree(spr)
  local nodes = {}
  if not spr then return {}, {} end

  local totalTags = #spr.tags
  for i = 1, totalTags do
    local tag = spr.tags[i]
    local ok, fromNum, toNum, name = pcall(function()
      return tag.fromFrame.frameNumber, tag.toFrame.frameNumber, tag.name
    end)
    if ok and fromNum and toNum then
      nodes[#nodes + 1] = {
        tag = tag,
        name = (name and name ~= "") and name or "Tag",
        from = fromNum,
        to = toNum,
        length = toNum - fromNum + 1,
        origIndex = i,
        children = {},
        parent = nil,
        depth = 0
      }
    end
  end

  for _, child in ipairs(nodes) do
    local bestParent = nil
    for _, cand in ipairs(nodes) do
      if cand ~= child and cand.from <= child.from and cand.to >= child.to then
        local valid = (cand.length > child.length) or
                      (cand.length == child.length and cand.origIndex < child.origIndex)
        if valid then
          if not bestParent or cand.length < bestParent.length or
             (cand.length == bestParent.length and cand.origIndex > bestParent.origIndex) then
            bestParent = cand
          end
        end
      end
    end
    if bestParent then
      child.parent = bestParent
      bestParent.children[#bestParent.children + 1] = child
    end
  end

  local function sortList(list)
    table.sort(list, function(a, b)
      if a.from ~= b.from then return a.from < b.from end
      if a.length ~= b.length then return a.length > b.length end
      return a.origIndex < b.origIndex
    end)
    for _, n in ipairs(list) do
      sortList(n.children)
    end
  end

  local rootList = {}
  for _, n in ipairs(nodes) do
    if not n.parent then
      rootList[#rootList + 1] = n
    end
  end

  sortList(rootList)
  assignDepth(rootList, 0, "")
  return rootList, nodes
end

local function isExpanded(node)
  return node ~= nil and node.uid ~= nil and expandedNodes[node.uid] == true
end

local function setExpanded(node, val)
  if not node or not node.uid then return end
  expandedNodes[node.uid] = val and true or nil
end

local function hasAnyExpandedInView()
  for _, row in ipairs(visibleRows) do
    if #row.node.children > 0 and isExpanded(row.node) then
      return true
    end
  end
  return false
end

local function resolveNavStack()
  local resolved = {}
  local list = roots

  for _, entry in ipairs(navStack) do
    local found = nil
    for _, n in ipairs(list) do
      if entry.tag and n.tag == entry.tag then
        found = n
        break
      end
    end
    if not found then
      for _, n in ipairs(list) do
        if n.from == entry.from and n.to == entry.to and n.name == entry.name then
          found = n
          break
        end
      end
    end
    if not found then
      for _, n in ipairs(list) do
        if n.from == entry.from and n.to == entry.to and #n.children > 0 then
          found = n
          break
        end
      end
    end

    if found and #found.children > 0 then
      resolved[#resolved + 1] = {
        tag = found.tag,
        name = found.name,
        from = found.from,
        to = found.to,
        node = found,
        savedScroll = entry.savedScroll or 0
      }
      list = found.children
    else
      break
    end
  end

  navStack = resolved
end

local function getCurrentFolder()
  if #navStack > 0 then
    return navStack[#navStack].node
  end
  return nil
end

local function rebuildVisibleRows()
  visibleRows = {}
  resolveNavStack()
  local folder = getCurrentFolder()
  local baseList = folder and folder.children or roots

  -- Construye la lista visible respetando cualquier nodo desplegado ahi mismo ([▼])
  local function addNodes(list, inlineDepth, activeGuides, parentCol)
    local count = #list
    for i, n in ipairs(list) do
      local isLast = (i == count)
      local rowGuides = {}
      for d = 1, inlineDepth - 1 do
        rowGuides[d] = activeGuides[d]
      end

      visibleRows[#visibleRows + 1] = {
        node = n,
        inlineDepth = inlineDepth,
        guides = rowGuides,
        isLast = isLast,
        parentColor = parentCol
      }

      if #n.children > 0 and isExpanded(n) then
        local rawCol = getNodeColor(n)
        local myColor = isDarkTagColor(rawCol) and tc.group_border or mixColor(rawCol, tc.bg, 0.35)
        local nextGuides = {}
        for d = 1, inlineDepth - 1 do
          nextGuides[d] = activeGuides[d]
        end
        if inlineDepth >= 1 then
          nextGuides[inlineDepth] = (not isLast) and parentCol or nil
        end
        addNodes(n.children, inlineDepth + 1, nextGuides, myColor)
      end
    end
  end

  addNodes(baseList, 0, {}, nil)
end

local function refreshData(resetScroll)
  roots, allNodes = buildTagTree(app.activeSprite)
  rebuildVisibleRows()
  if resetScroll then
    scrollY = 0
  end
end

--------------------------------------------------------------------------------
-- Ir al primer frame del Tag manteniendo la capa activa actual
--------------------------------------------------------------------------------
local function jumpToTagFirstFrame(tag)
  local spr = app.activeSprite
  if not spr or not tag then return end

  local ok, fromNum = pcall(function()
    return tag.fromFrame.frameNumber
  end)
  if not ok or not fromNum then return end

  local maxF = #spr.frames
  if maxF < 1 then return end
  fromNum = math.max(1, math.min(fromNum, maxF))

  local currentLayer = app.activeLayer
  isJumpingFrame = true

  pcall(function() app.range:clear() end)

  if currentLayer then
    pcall(function()
      if currentLayer.sprite == spr then
        app.activeLayer = currentLayer
      end
    end)
  end

  -- Aseprite solo desplaza el Timeline lo minimo necesario: si venimos desde la izquierda,
  -- deja el frame destino pegado al borde derecho. Para colocarlo al inicio/centro-izquierda
  -- de la barra y ver todos los frames siguientes del grupo:
  -- 1) Empujamos la vista al final derecho (maxF)
  -- 2) Retrocedemos unos pocos frames antes de fromNum (margen izquierdo de 6 frames)
  -- 3) Seleccionamos exactamente fromNum
  if maxF > 1 then
    app.activeFrame = spr.frames[maxF]
    local leftMargin = 6
    local leftAnchor = math.max(1, fromNum - leftMargin)
    app.activeFrame = spr.frames[leftAnchor]
  end

  app.activeFrame = spr.frames[fromNum]

  if currentLayer then
    pcall(function()
      if currentLayer.sprite == spr then
        app.activeLayer = currentLayer
      end
    end)
  end

  isJumpingFrame = false
  lastSelectedTag = tag
  app.refresh()
end

--------------------------------------------------------------------------------
-- Geometria y Scroll
--------------------------------------------------------------------------------
local function getListTop()
  return TOOLBAR_H + 2
end

local function getContentHeight()
  if #visibleRows == 0 then return 0 end
  return #visibleRows * ROW_STEP + 4
end

local function getListViewHeight()
  return math.max(20, canvasH - getListTop())
end

local function getMaxScroll()
  return math.max(0, getContentHeight() - getListViewHeight())
end

local function needsScrollbar()
  return getMaxScroll() > 0
end

local function clampScroll()
  local m = getMaxScroll()
  if scrollY > m then scrollY = m end
  if scrollY < 0 then scrollY = 0 end
end

local function getListWidth()
  if needsScrollbar() then
    return math.max(48, canvasW - SB_W - 2)
  end
  return math.max(48, canvasW)
end

local function getScrollbarThumbRect()
  local listTop = getListTop()
  local viewH = getListViewHeight()
  local contentH = math.max(1, getContentHeight())
  local thumbH = math.max(14, math.min(viewH, math.floor(viewH * viewH / contentH)))
  local maxS = getMaxScroll()
  local thumbY = listTop
  if maxS > 0 then
    thumbY = listTop + math.floor((viewH - thumbH) * (scrollY / maxS))
  end
  return Rectangle(canvasW - SB_W, thumbY, SB_W, thumbH)
end

local function getToolbarRects(w)
  local compact = (TOOLBAR_H <= 16)
  local pad = compact and 2 or 3
  local gap = compact and 1 or 2
  local y = compact and 1 or 2
  local h = TOOLBAR_H - y * 2
  local btnW = math.max(12, math.min(18, h + 2))

  local refreshRect = Rectangle(w - pad - btnW, y, btnW, h)
  local foldRect    = Rectangle(refreshRect.x - gap - btnW, y, btnW, h)

  if #navStack > 0 then
    local backRect = Rectangle(pad, y, btnW, h)
    local homeRect = Rectangle(backRect.x + btnW + gap, y, btnW, h)
    local pinX = homeRect.x + btnW + gap + 1
    local pinW = math.max(20, foldRect.x - gap - 1 - pinX)
    local pinRect = Rectangle(pinX, y, pinW, h)
    return backRect, homeRect, pinRect, foldRect, refreshRect
  end

  return nil, nil, nil, foldRect, refreshRect
end

-- Devuelve: toggleRect (desplegar ahi mismo), mainRect (ir al frame 1), enterRect (aislar seccion)
local function getRowRects(idx)
  local row = visibleRows[idx]
  if not row then return nil, nil, nil end

  local node = row.node
  local ry = getListTop() + ((uiZoom < 0.58) and 1 or 2) + (idx - 1) * ROW_STEP - scrollY
  local indent = (row.inlineDepth or 0) * INDENT_W
  local rx = PAD_X + indent
  local rw = math.max(44, getListWidth() - PAD_X * 2 - indent)

  if #node.children > 0 then
    local btnGap     = (uiZoom < 0.52) and 1 or ((uiZoom < 0.63) and 2 or 3)
    local toggleRect = Rectangle(rx, ry, BTN_SIDE_W, ROW_H)
    local enterRect  = Rectangle(rx + rw - BTN_SIDE_W, ry, BTN_SIDE_W, ROW_H)
    local mainX      = rx + BTN_SIDE_W + btnGap
    local mainW      = math.max(24, enterRect.x - btnGap - mainX)
    local mainRect   = Rectangle(mainX, ry, mainW, ROW_H)
    return toggleRect, mainRect, enterRect
  else
    -- Animacion final (hoja): ligeramente desplazada para alinearse bajo el nombre del padre
    local leafShift = (row.inlineDepth > 0) and ((uiZoom < 0.58) and 3 or 6) or 0
    local mainRect = Rectangle(rx + leafShift, ry, math.max(28, rw - leafShift), ROW_H)
    return nil, mainRect, nil
  end
end

local function pointInRect(px, py, r)
  return r ~= nil and px >= r.x and px < (r.x + r.width) and py >= r.y and py < (r.y + r.height)
end

--------------------------------------------------------------------------------
-- Dibujo de iconos pixel-art y tarjetas jerarquicas
--------------------------------------------------------------------------------
local function prevUtf8Boundary(str, bytePos)
  while bytePos > 0 do
    local b = str:byte(bytePos)
    bytePos = bytePos - 1
    if not b or b < 128 or b >= 192 then
      return bytePos
    end
  end
  return 0
end

local function fitText(gc, str, maxW)
  if not str or str == "" or maxW <= 8 then return "" end
  if gc:measureText(str).width <= maxW then return str end
  local len = #str
  while len > 0 do
    len = prevUtf8Boundary(str, len)
    if len <= 0 then break end
    local cand = str:sub(1, len) .. ".."
    if gc:measureText(cand).width <= maxW then
      return cand
    end
  end
  return ".."
end

local function drawCenteredText(gc, str, rect, col)
  gc.color = col
  local txt = fitText(gc, str, rect.width - 4)
  local sz = gc:measureText(txt)
  local tx = rect.x + math.max(2, math.floor((rect.width - sz.width) / 2))
  local ty = rect.y + math.floor((rect.height - sz.height) / 2)
  gc:fillText(txt, tx, ty)
end

local function drawButtonBox(gc, rect, bgCol, borderCol)
  gc.color = bgCol
  gc:fillRect(rect)
  gc.color = borderCol
  gc:strokeRect(rect)
end

local function drawChevronLeft(gc, cx, cy, col, mini)
  gc.color = col
  if mini then
    gc:fillRect(Rectangle(cx + 1, cy - 2, 1, 5))
    gc:fillRect(Rectangle(cx,     cy - 1, 1, 3))
    gc:fillRect(Rectangle(cx - 1, cy,     1, 1))
    return
  end
  gc:fillRect(Rectangle(cx + 1, cy - 3, 1, 7))
  gc:fillRect(Rectangle(cx,     cy - 2, 1, 5))
  gc:fillRect(Rectangle(cx - 1, cy - 1, 1, 3))
  gc:fillRect(Rectangle(cx - 2, cy,     1, 1))
end

local function drawHomeIcon(gc, cx, cy, col, mini)
  gc.color = col
  if mini then
    gc:fillRect(Rectangle(cx,     cy - 3, 1, 1))
    gc:fillRect(Rectangle(cx - 1, cy - 2, 3, 1))
    gc:fillRect(Rectangle(cx - 2, cy - 1, 5, 1))
    gc:fillRect(Rectangle(cx - 1, cy,     3, 3))
    return
  end
  gc:fillRect(Rectangle(cx,     cy - 4, 1, 1))
  gc:fillRect(Rectangle(cx - 1, cy - 3, 3, 1))
  gc:fillRect(Rectangle(cx - 2, cy - 2, 5, 1))
  gc:fillRect(Rectangle(cx - 3, cy - 1, 7, 1))
  gc:fillRect(Rectangle(cx - 2, cy,     5, 4))
  gc.color = tc.btn_bg
  gc:fillRect(Rectangle(cx,     cy + 1, 1, 3))
end

-- Flecha derecha (▶: plegado)
local function drawChevronRight(gc, cx, cy, col, mini)
  gc.color = col
  if mini then
    gc:fillRect(Rectangle(cx - 1, cy - 2, 1, 5))
    gc:fillRect(Rectangle(cx,     cy - 1, 1, 3))
    gc:fillRect(Rectangle(cx + 1, cy,     1, 1))
    return
  end
  gc:fillRect(Rectangle(cx - 2, cy - 3, 1, 7))
  gc:fillRect(Rectangle(cx - 1, cy - 2, 1, 5))
  gc:fillRect(Rectangle(cx,     cy - 1, 1, 3))
  gc:fillRect(Rectangle(cx + 1, cy,     1, 1))
end

-- Flecha abajo (▼: desplegado ahi mismo)
local function drawChevronDown(gc, cx, cy, col, mini)
  gc.color = col
  if mini then
    gc:fillRect(Rectangle(cx - 2, cy - 1, 5, 1))
    gc:fillRect(Rectangle(cx - 1, cy,     3, 1))
    gc:fillRect(Rectangle(cx,     cy + 1, 1, 1))
    return
  end
  gc:fillRect(Rectangle(cx - 3, cy - 2, 7, 1))
  gc:fillRect(Rectangle(cx - 2, cy - 1, 5, 1))
  gc:fillRect(Rectangle(cx - 1, cy,     3, 1))
  gc:fillRect(Rectangle(cx,     cy + 1, 1, 1))
end

-- Icono "Entrar / Aislar seccion" (flecha entrando en recuadro [->])
local function drawEnterSectionIcon(gc, cx, cy, col, mode)
  gc.color = col
  if mode == "mini" then
    gc:fillRect(Rectangle(cx + 1, cy - 2, 2, 1))
    gc:fillRect(Rectangle(cx + 2, cy - 2, 1, 5))
    gc:fillRect(Rectangle(cx + 1, cy + 2, 2, 1))
    gc:fillRect(Rectangle(cx - 2, cy,     3, 1))
    gc:fillRect(Rectangle(cx - 1, cy - 1, 1, 3))
    return
  elseif mode == "med" then
    gc:fillRect(Rectangle(cx + 1, cy - 3, 2, 1))
    gc:fillRect(Rectangle(cx + 2, cy - 3, 1, 7))
    gc:fillRect(Rectangle(cx + 1, cy + 3, 2, 1))
    gc:fillRect(Rectangle(cx - 3, cy,     4, 1))
    gc:fillRect(Rectangle(cx - 1, cy - 1, 1, 3))
    return
  end
  -- Marco derecho "]"
  gc:fillRect(Rectangle(cx + 1, cy - 4, 3, 1))
  gc:fillRect(Rectangle(cx + 3, cy - 4, 1, 9))
  gc:fillRect(Rectangle(cx + 1, cy + 4, 3, 1))
  -- Flecha "->" apuntando adentro
  gc:fillRect(Rectangle(cx - 4, cy,     6, 1))
  gc:fillRect(Rectangle(cx - 1, cy - 2, 1, 5))
  gc:fillRect(Rectangle(cx,     cy - 1, 1, 3))
end

local function drawFolderIcon(gc, ix, iy, col, isOpen, bgCol, mini)
  if mini then
    if isDarkTagColor(col) then
      gc.color = tc.group_border
      gc:fillRect(Rectangle(ix - 1, iy, 8, 5))
    end
    gc.color = col
    gc:fillRect(Rectangle(ix, iy, 3, 1))
    gc:fillRect(Rectangle(ix, iy + 1, 6, 4))
    if isOpen then
      gc.color = bgCol
      gc:fillRect(Rectangle(ix + 1, iy + 2, 4, 1))
    end
    return
  end
  if isDarkTagColor(col) then
    gc.color = tc.group_border
    gc:fillRect(Rectangle(ix - 1, iy - 1, 6, 3))
    gc:fillRect(Rectangle(ix - 1, iy + 1, 12, 8))
  end
  gc.color = col
  gc:fillRect(Rectangle(ix, iy, 4, 2))
  gc:fillRect(Rectangle(ix, iy + 2, 10, 6))
  if isOpen then
    gc.color = bgCol
    gc:fillRect(Rectangle(ix + 1, iy + 3, 8, 1))
    gc.color = isDarkTagColor(col) and Color{ r = 36, g = 36, b = 40, a = 255 } or mixColor(col, Color{ r = 255, g = 255, b = 255, a = 255 }, 0.25)
    gc:fillRect(Rectangle(ix + 1, iy + 4, 9, 4))
  else
    gc.color = isDarkTagColor(col) and tc.group_border or mixColor(col, Color{ r = 0, g = 0, b = 0, a = 255 }, 0.25)
    gc:fillRect(Rectangle(ix + 1, iy + 3, 8, 1))
  end
end

local function drawAnimIcon(gc, ix, iy, col, mini)
  if mini then
    if isDarkTagColor(col) then
      gc.color = tc.group_border
      gc:fillRect(Rectangle(ix, iy, 4, 4))
    end
    gc.color = col
    gc:fillRect(Rectangle(ix + 1, iy,     2, 4))
    gc:fillRect(Rectangle(ix,     iy + 1, 4, 2))
    return
  end
  if isDarkTagColor(col) then
    gc.color = tc.group_border
    gc:fillRect(Rectangle(ix + 1, iy - 1, 4, 1))
    gc:fillRect(Rectangle(ix,     iy,     6, 1))
    gc:fillRect(Rectangle(ix - 1, iy + 1, 8, 4))
    gc:fillRect(Rectangle(ix,     iy + 5, 6, 1))
    gc:fillRect(Rectangle(ix + 1, iy + 6, 4, 1))
  end
  gc.color = col
  gc:fillRect(Rectangle(ix + 2, iy,     2, 1))
  gc:fillRect(Rectangle(ix + 1, iy + 1, 4, 1))
  gc:fillRect(Rectangle(ix,     iy + 2, 6, 2))
  gc:fillRect(Rectangle(ix + 1, iy + 4, 4, 1))
  gc:fillRect(Rectangle(ix + 2, iy + 5, 2, 1))
end

local function drawRefreshIcon(gc, cx, cy, col, mini)
  gc.color = col
  if mini then
    gc:fillRect(Rectangle(cx - 2, cy - 2, 4, 1))
    gc:fillRect(Rectangle(cx - 2, cy - 1, 1, 3))
    gc:fillRect(Rectangle(cx - 2, cy + 2, 4, 1))
    gc:fillRect(Rectangle(cx + 1, cy - 3, 1, 3))
    gc:fillRect(Rectangle(cx + 2, cy - 2, 1, 2))
    return
  end
  gc:fillRect(Rectangle(cx - 3, cy - 4, 6, 1))
  gc:fillRect(Rectangle(cx - 4, cy - 3, 1, 6))
  gc:fillRect(Rectangle(cx - 3, cy + 3, 6, 1))
  gc:fillRect(Rectangle(cx + 3, cy + 1, 1, 2))
  gc:fillRect(Rectangle(cx + 2, cy - 5, 1, 4))
  gc:fillRect(Rectangle(cx + 3, cy - 4, 1, 3))
  gc:fillRect(Rectangle(cx + 1, cy - 2, 3, 1))
end

local function getActiveFrameNumber()
  local spr = app.activeSprite
  if not spr or not app.activeFrame then return nil end
  local ok, num = pcall(function() return app.activeFrame.frameNumber end)
  return ok and num or nil
end

local function isNodeActiveTarget(node, activeFrameNum)
  if not node then return false end
  if lastSelectedTag and node.tag == lastSelectedTag and activeFrameNum == node.from then
    return true
  end
  return activeFrameNum ~= nil and activeFrameNum == node.from
end

-- Lineas conectoras coloreadas segun el grupo padre para no perderse nunca al desplegar
local function paintTreeGuides(gc, row, ry, firstBoxX)
  local d = row.inlineDepth or 0
  if d <= 0 then return end

  local guideOff = math.max(3, math.floor(INDENT_W * 0.50))

  -- 1. Lineas verticales continuas de ancestros que aun tienen mas hermanos debajo
  for colIdx = 1, d - 1 do
    local gCol = row.guides[colIdx]
    if gCol then
      local gx = PAD_X + (colIdx - 1) * INDENT_W + guideOff
      gc.color = gCol
      gc:fillRect(Rectangle(gx, ry - ROW_GAP, 1, ROW_STEP))
    end
  end

  -- 2. Conector ├─ o └─ desde el padre directo hasta esta fila
  local px = PAD_X + (d - 1) * INDENT_W + guideOff
  local midY = ry + math.floor(ROW_H / 2)
  local vHeight = row.isLast and (midY - (ry - ROW_GAP) + 1) or ROW_STEP
  local hWidth  = math.max(1, firstBoxX - px - 1)

  gc.color = row.parentColor or tc.border
  gc:fillRect(Rectangle(px, ry - ROW_GAP, 1, vHeight))
  gc:fillRect(Rectangle(px + 1, midY, hWidth, 1))
end

local function paintRow(gc, idx, activeFrameNum)
  local row = visibleRows[idx]
  if not row then return end
  local node = row.node

  local toggleRect, mainRect, enterRect = getRowRects(idx)
  if not mainRect then return end

  local listTop = getListTop()
  if (mainRect.y + mainRect.height) < listTop or mainRect.y > canvasH then
    return
  end

  local firstX = toggleRect and toggleRect.x or mainRect.x
  paintTreeGuides(gc, row, mainRect.y, firstX)

  local hasChildren  = #node.children > 0
  local openInline   = hasChildren and isExpanded(node)
  local accent       = getNodeColor(node)
  local uiAccent     = getReadableAccent(accent)
  local darkTag      = isDarkTagColor(accent)
  local containsHead = activeFrameNum ~= nil and activeFrameNum >= node.from and activeFrameNum <= node.to
  local isTarget     = isNodeActiveTarget(node, activeFrameNum)

  local baseGroupBg  = (node.depth == 0) and tc.group_bg or tc.sub_bg

  -- 1. Boton izquierdo [▶ / ▼]: desplegar o plegar AHI MISMO
  local miniChev = (ROW_H <= 12)
  local miniRow  = (ROW_H <= 13)
  if hasChildren and toggleRect then
    local isHov = (hoverZone == ("toggle_" .. idx))
    local tBg = isHov and tc.group_hover or (openInline and mixColor(baseGroupBg, uiAccent, 0.14) or baseGroupBg)
    local tBorder = (isHov or openInline) and uiAccent or tc.group_border
    drawButtonBox(gc, toggleRect, tBg, tBorder)

    local cx = toggleRect.x + math.floor(toggleRect.width / 2)
    local cy = toggleRect.y + math.floor(toggleRect.height / 2)
    if openInline then
      drawChevronDown(gc, cx, cy, uiAccent, miniChev)
    else
      drawChevronRight(gc, cx, cy, uiAccent, miniChev)
    end
  end

  -- 2. Tarjeta central: saltar al primer frame del Tag en la capa actual
  local isMainHov = (hoverZone == ("main_" .. idx))
  local cardBg, cardBorder
  if hasChildren then
    cardBg     = isMainHov and tc.group_hover or baseGroupBg
    cardBorder = isTarget and tc.active_border or ((isMainHov or openInline) and uiAccent or tc.group_border)
  else
    cardBg     = isMainHov and tc.leaf_hover or tc.leaf_bg
    cardBorder = isTarget and tc.active_border or (isMainHov and uiAccent or tc.leaf_border)
  end

  if isTarget then
    cardBg = darkTag and mixColor(cardBg, tc.active_border, 0.10) or mixColor(cardBg, accent, 0.16)
  elseif containsHead then
    cardBg = darkTag and mixColor(cardBg, tc.active_border, 0.05) or mixColor(cardBg, accent, 0.08)
  end

  drawButtonBox(gc, mainRect, cardBg, cardBorder)

  -- Franja izquierda con el color EXACTO del Tag en el Timeline
  local stripeW = miniRow and ((node.depth == 0 and hasChildren) and 3 or 2) or ((node.depth == 0 and hasChildren) and 4 or 3)
  gc.color = accent
  gc:fillRect(Rectangle(mainRect.x + 1, mainRect.y + 1, stripeW, mainRect.height - 2))
  if darkTag then
    gc.color = tc.group_border
    gc:fillRect(Rectangle(mainRect.x + 1 + stripeW, mainRect.y + 1, 1, mainRect.height - 2))
  end

  -- Icono de Carpeta (abierta si esta desplegada) o Rombo de animacion final
  local iconX = mainRect.x + stripeW + (miniRow and 3 or 5)
  local textX = iconX
  if hasChildren then
    local iconH = miniRow and 5 or 8
    local iy = mainRect.y + math.floor((mainRect.height - iconH) / 2)
    drawFolderIcon(gc, iconX, iy, accent, openInline, cardBg, miniRow)
    textX = iconX + (miniRow and 8 or 13)
  else
    local iconH = miniRow and 4 or 6
    local iy = mainRect.y + math.floor((mainRect.height - iconH) / 2)
    drawAnimIcon(gc, iconX, iy, accent, miniRow)
    textX = iconX + (miniRow and 6 or 9)
  end

  -- Contador (N) y rango [inicio-fin] alineados a la derecha de la tarjeta central
  local rangeStr = "[" .. node.from .. "-" .. node.to .. "]"
  local countStr = hasChildren and ("(" .. #node.children .. ") ") or ""
  local fullRight = countStr .. rangeStr
  local rSz = gc:measureText(fullRight)
  local rightX = mainRect.x + mainRect.width - rSz.width - 5
  local textY  = mainRect.y + math.floor((mainRect.height - rSz.height) / 2)

  local maxNameW = rightX - textX - 5
  if maxNameW < 26 then
    rSz = gc:measureText(rangeStr)
    rightX = mainRect.x + mainRect.width - rSz.width - 4
    maxNameW = rightX - textX - 4
    if maxNameW >= 18 then
      gc.color = tc.text_dim
      gc:fillText(rangeStr, rightX, textY)
    else
      maxNameW = mainRect.x + mainRect.width - textX - 4
    end
  else
    if hasChildren then
      local cSz = gc:measureText(countStr)
      gc.color = uiAccent
      gc:fillText(countStr, rightX, textY)
      gc.color = tc.text_dim
      gc:fillText(rangeStr, rightX + cSz.width, textY)
    else
      gc.color = tc.text_dim
      gc:fillText(rangeStr, rightX, textY)
    end
  end

  gc.color = tc.text
  gc:fillText(fitText(gc, node.name, maxNameW), textX, textY)

  -- 3. Boton derecho [⇥]: entrar / aislar esa subseccion como carpeta enfocada
  if hasChildren and enterRect then
    local isEnterHov = (hoverZone == ("enter_" .. idx))
    local enterMode  = (ROW_H <= 11) and "mini" or ((ROW_H <= 13) and "med" or nil)
    drawButtonBox(
      gc, enterRect,
      isEnterHov and tc.group_hover or baseGroupBg,
      isEnterHov and uiAccent or tc.group_border
    )
    drawEnterSectionIcon(
      gc,
      enterRect.x + math.floor(enterRect.width / 2),
      enterRect.y + math.floor(enterRect.height / 2),
      isEnterHov and uiAccent or tc.text_dim,
      enterMode
    )
  end
end

local function getHoverHintText()
  if zoomNotice then return zoomNotice end
  if not hoverZone then return nil end
  if hoverZone:sub(1, 7) == "toggle_" and hoverNode then
    return (isExpanded(hoverNode) and "Ocultar " or "Desplegar ") .. hoverNode.name
  elseif hoverZone:sub(1, 6) == "enter_" and hoverNode then
    return "Aislar: " .. hoverNode.name
  elseif hoverZone == "tb_fold" then
    return hasAnyExpandedInView() and "Plegar todo" or "Desplegar todo"
  elseif hoverZone == "tb_refresh" then
    return "Actualizar"
  elseif hoverZone == "tb_back" then
    return "Regresar"
  elseif hoverZone == "tb_home" then
    return "Volver al inicio"
  elseif hoverZone == "pinned_parent" then
    local f = getCurrentFolder()
    return f and ("Ir al inicio de " .. f.name) or nil
  end
  return nil
end

local function paintHeader(gc)
  local listTop = getListTop()

  -- Una sola barra superior compacta (20px)
  gc.color = tc.toolbar_bg
  gc:fillRect(Rectangle(0, 0, canvasW, listTop))
  gc.color = tc.border
  gc:fillRect(Rectangle(0, listTop - 1, canvasW, 1))

  local backRect, homeRect, pinRect, foldRect, refreshRect = getToolbarRects(canvasW)
  local anyOpen = hasAnyExpandedInView()
  local miniTb  = (TOOLBAR_H <= 16)
  local sampleH = gc:measureText("A").height
  local textY   = math.max(0, math.floor((TOOLBAR_H - sampleH) / 2))
  local hint    = getHoverHintText()

  -- Icono derecho 1: Plegar / Abrir todo (solo icono compacto)
  drawButtonBox(
    gc, foldRect,
    hoverZone == "tb_fold" and tc.btn_hover or tc.btn_bg,
    tc.border
  )
  local fcx = foldRect.x + math.floor(foldRect.width / 2)
  local fcy = foldRect.y + math.floor(foldRect.height / 2)
  if anyOpen then
    drawChevronDown(gc, fcx, fcy, tc.text, miniTb)
  else
    drawChevronRight(gc, fcx, fcy, tc.text, miniTb)
  end

  -- Icono derecho 2: Actualizar
  drawButtonBox(
    gc, refreshRect,
    hoverZone == "tb_refresh" and tc.btn_hover or tc.btn_bg,
    tc.border
  )
  drawRefreshIcon(
    gc,
    refreshRect.x + math.floor(refreshRect.width / 2),
    refreshRect.y + math.floor(refreshRect.height / 2),
    tc.text,
    miniTb
  )

  breadcrumbZones = {}
  if #navStack > 0 and backRect and homeRect and pinRect then
    -- Botones compactos [<] y [Inicio] solo aparecen cuando entraste a una seccion
    drawButtonBox(gc, backRect, hoverZone == "tb_back" and tc.btn_hover or tc.btn_bg, tc.border)
    drawChevronLeft(gc, backRect.x + math.floor(backRect.width / 2), backRect.y + math.floor(backRect.height / 2), tc.text, miniTb)

    drawButtonBox(gc, homeRect, hoverZone == "tb_home" and tc.btn_hover or tc.btn_bg, tc.border)
    drawHomeIcon(gc, homeRect.x + math.floor(homeRect.width / 2), homeRect.y + math.floor(homeRect.height / 2), tc.text, miniTb)

    -- Pastilla compacta del grupo actual en la misma barra
    local folder = getCurrentFolder()
    if folder then
      local accent = getNodeColor(folder)
      local uiAccent = getReadableAccent(accent)
      local isPinHov = (hoverZone == "pinned_parent")
      local exact = isNodeActiveTarget(folder, getActiveFrameNumber())

      drawButtonBox(
        gc, pinRect,
        isPinHov and tc.group_hover or tc.pinned_bg,
        exact and tc.active_border or uiAccent
      )
      gc.color = accent
      gc:fillRect(Rectangle(pinRect.x + 1, pinRect.y + 1, 3, pinRect.height - 2))

      local lbl = hint or (folder.name .. " [" .. folder.from .. "-" .. folder.to .. "]")
      gc.color = hint and tc.hint_color or tc.text
      gc:fillText(fitText(gc, lbl, pinRect.width - 10), pinRect.x + 7, textY)
    end
  else
    -- En vista raiz: sin botones de regresar/inicio; solo resumen discreto o tooltip a la izquierda
    local maxTxtW = math.max(20, foldRect.x - PAD_X - 6)
    if hint then
      gc.color = tc.hint_color
      gc:fillText(fitText(gc, hint, maxTxtW), PAD_X, textY)
    else
      local af = getActiveFrameNumber()
      local summary = #roots .. " grupos (" .. #allNodes .. ")" .. (af and ("  F:" .. af) or "")
      gc.color = tc.text_dim
      gc:fillText(fitText(gc, summary, maxTxtW), PAD_X, textY)
    end
  end
end

local function paintScrollbar(gc)
  if not needsScrollbar() then return end
  local listTop = getListTop()
  local viewH = getListViewHeight()
  local sx = canvasW - SB_W

  gc.color = tc.sb_track
  gc:fillRect(Rectangle(sx, listTop, SB_W, viewH))

  local thumb = getScrollbarThumbRect()
  local isHov = sbDragging or (hoverZone == "scrollbar")
  local sbPad = (SB_W <= 7) and 1 or 2
  gc.color = isHov and tc.sb_thumb_hov or tc.sb_thumb
  gc:fillRect(Rectangle(thumb.x + sbPad, thumb.y + 1, math.max(3, thumb.width - sbPad * 2), math.max(8, thumb.height - 2)))
end

local function onPaint(ev)
  captureLiveBounds()
  local gc = ev.context
  canvasW = gc.width
  canvasH = gc.height
  clampScroll()

  gc.color = tc.bg
  gc:fillRect(Rectangle(0, 0, canvasW, canvasH))

  local activeFrameNum = getActiveFrameNumber()

  if #visibleRows == 0 then
    local listTop = getListTop()
    local viewH = getListViewHeight()
    local msg = app.activeSprite and "No hay Tags (usa F2)." or "Abre un sprite."
    local sz = gc:measureText(msg)
    gc.color = tc.text_dim
    gc:fillText(
      fitText(gc, msg, canvasW - 12),
      math.max(6, math.floor((canvasW - sz.width) / 2)),
      listTop + math.floor((viewH - sz.height) / 2)
    )
  else
    for i = 1, #visibleRows do
      paintRow(gc, i, activeFrameNum)
    end
  end

  paintScrollbar(gc)
  paintHeader(gc)
end

--------------------------------------------------------------------------------
-- Interaccion con el raton
--------------------------------------------------------------------------------
local function hitTest(mx, my)
  local backRect, homeRect, pinRect, foldRect, refreshRect = getToolbarRects(canvasW)
  local listTop = getListTop()
  if my < listTop then
    if pointInRect(mx, my, backRect)    then return "tb_back", nil, nil end
    if pointInRect(mx, my, homeRect)    then return "tb_home", nil, nil end
    if pointInRect(mx, my, pinRect)     then return "pinned_parent", nil, getCurrentFolder() end
    if pointInRect(mx, my, foldRect)    then return "tb_fold", nil, nil end
    if pointInRect(mx, my, refreshRect) then return "tb_refresh", nil, nil end
    return nil, nil, nil
  end

  if needsScrollbar() and mx >= (canvasW - SB_W) then
    return "scrollbar", nil, nil
  end

  for i = 1, #visibleRows do
    local toggleRect, mainRect, enterRect = getRowRects(i)
    local node = visibleRows[i].node
    if pointInRect(mx, my, toggleRect) then
      return "toggle_" .. i, i, node
    end
    if pointInRect(mx, my, enterRect) then
      return "enter_" .. i, i, node
    end
    if pointInRect(mx, my, mainRect) then
      return "main_" .. i, i, node
    end
  end

  return nil, nil, nil
end

local function toggleInlineNode(node)
  if not node or #node.children == 0 then return end
  setExpanded(node, not isExpanded(node))
  rebuildVisibleRows()
  clampScroll()
  if dlg then dlg:repaint() end
end

local function enterSection(node)
  if not node or #node.children == 0 then return end
  navStack[#navStack + 1] = {
    tag = node.tag,
    name = node.name,
    from = node.from,
    to = node.to,
    node = node,
    savedScroll = scrollY
  }
  scrollY = 0
  rebuildVisibleRows()
  jumpToTagFirstFrame(node.tag)
  if dlg then dlg:repaint() end
end

local function onMouseDown(ev)
  skipNextDblClick = false
  local zone, idx, node = hitTest(ev.x, ev.y)

  if zone == "tb_back" then
    skipNextDblClick = true
    if #navStack > 0 then
      local popped = table.remove(navStack)
      refreshData(false)
      scrollY = (popped and popped.savedScroll) or 0
      clampScroll()
      dlg:repaint()
    end
    return
  end

  if zone == "tb_home" then
    skipNextDblClick = true
    if #navStack > 0 then
      local firstSaved = navStack[1] and navStack[1].savedScroll or 0
      navStack = {}
      refreshData(false)
      scrollY = firstSaved
      clampScroll()
      dlg:repaint()
    end
    return
  end

  if zone == "tb_fold" then
    skipNextDblClick = true
    local folder = getCurrentFolder()
    local baseList = folder and folder.children or roots
    if hasAnyExpandedInView() then
      -- Plegar todos los desplegables abiertos dentro de la vista actual
      local function collapseSubtree(list)
        for _, n in ipairs(list) do
          setExpanded(n, false)
          collapseSubtree(n.children)
        end
      end
      collapseSubtree(baseList)
    else
      -- Abrir el primer nivel de la vista actual ahi mismo
      for _, n in ipairs(baseList) do
        if #n.children > 0 then
          setExpanded(n, true)
        end
      end
    end
    rebuildVisibleRows()
    clampScroll()
    dlg:repaint()
    return
  end

  if zone == "tb_refresh" then
    skipNextDblClick = true
    refreshTheme()
    refreshData(false)
    clampScroll()
    dlg:repaint()
    return
  end

  if zone and zone:sub(1, 3) == "bc_" and idx ~= nil then
    skipNextDblClick = true
    local restoreScroll = 0
    if navStack[idx + 1] then
      restoreScroll = navStack[idx + 1].savedScroll or 0
    end
    while #navStack > idx do
      table.remove(navStack)
    end
    refreshData(false)
    scrollY = restoreScroll
    clampScroll()
    dlg:repaint()
    return
  end

  if zone == "pinned_parent" then
    skipNextDblClick = true
    local folder = getCurrentFolder()
    if folder then
      jumpToTagFirstFrame(folder.tag)
      dlg:repaint()
    end
    return
  end

  if zone == "scrollbar" then
    skipNextDblClick = true
    local thumb = getScrollbarThumbRect()
    if pointInRect(ev.x, ev.y, thumb) then
      sbDragging = true
      sbDragOffsetY = ev.y - thumb.y
    else
      local listTop = getListTop()
      local viewH = getListViewHeight()
      local trackRange = math.max(1, viewH - thumb.height)
      local ratio = math.max(0, math.min(1, (ev.y - listTop - thumb.height / 2) / trackRange))
      scrollY = math.floor(ratio * getMaxScroll())
      clampScroll()
      sbDragging = true
      sbDragOffsetY = math.floor(thumb.height / 2)
      dlg:repaint()
    end
    return
  end

  -- Clic en [▶ / ▼]: desplegar u ocultar subetiquetas AHI MISMO
  if zone and zone:sub(1, 7) == "toggle_" and node then
    skipNextDblClick = true
    toggleInlineNode(node)
    return
  end

  -- Clic en [⇥]: entrar / aislar esa seccion
  if zone and zone:sub(1, 6) == "enter_" and node then
    skipNextDblClick = true
    enterSection(node)
    return
  end

  -- Clic en el nombre/tarjeta: ir al primer frame del Tag en la capa actual
  if zone and zone:sub(1, 5) == "main_" and node then
    jumpToTagFirstFrame(node.tag)
    dlg:repaint()
    return
  end
end

local function onDblClick(ev)
  if skipNextDblClick then
    skipNextDblClick = false
    return
  end
  local zone, _, node = hitTest(ev.x, ev.y)
  if zone and zone:sub(1, 5) == "main_" and node and #node.children > 0 then
    -- Doble clic en el cuerpo del grupo despliega/pliega ahi mismo rapidamente
    toggleInlineNode(node)
  end
end

local function onMouseMove(ev)
  if sbDragging then
    local listTop = getListTop()
    local viewH = getListViewHeight()
    local thumb = getScrollbarThumbRect()
    local trackRange = math.max(1, viewH - thumb.height)
    local ratio = math.max(0, math.min(1, (ev.y - listTop - sbDragOffsetY) / trackRange))
    scrollY = math.floor(ratio * getMaxScroll())
    clampScroll()
    if dlg then dlg:repaint() end
    return
  end

  local zone, _, node = hitTest(ev.x, ev.y)
  if zone ~= hoverZone or node ~= hoverNode or zoomNotice ~= nil then
    hoverZone = zone
    hoverNode = node
    zoomNotice = nil
    if dlg then dlg:repaint() end
  end
end

local function onMouseUp()
  if sbDragging then
    sbDragging = false
    if dlg then dlg:repaint() end
  end
end

local function onMouseLeave()
  sbDragging = false
  if hoverZone ~= nil or hoverNode ~= nil or zoomNotice ~= nil then
    hoverZone = nil
    hoverNode = nil
    zoomNotice = nil
    if dlg then dlg:repaint() end
  end
end

local function onWheel(ev)
  local dy = ev.deltaY or 0
  if dy == 0 then return end

  -- Ctrl + Rueda del raton: Zoom in / Zoom out del tamano de filas
  if ev.ctrlKey or (app.os and app.os.macos and ev.metaKey) then
    local fineRange = (dy > 0 and uiZoom <= 0.65) or (dy < 0 and uiZoom < 0.65)
    local mag  = fineRange and 0.05 or 0.10
    local step = (dy < 0) and mag or -mag
    applyZoom(uiZoom + step)
    clampScroll()
    zoomNotice = "Zoom: " .. tostring(math.floor(uiZoom * 100 + 0.5)) .. "%"
    if dlg then dlg:repaint() end
    return
  end

  if not needsScrollbar() then return end
  scrollY = scrollY + dy * ROW_STEP
  clampScroll()
  local z, _, n = hitTest(ev.x, ev.y)
  hoverZone = z
  hoverNode = n
  if dlg then dlg:repaint() end
end

--------------------------------------------------------------------------------
-- Sincronizacion automatica con Aseprite
--------------------------------------------------------------------------------
local function detachSpriteListener()
  if attachedSprite and spriteChangeListener then
    pcall(function() attachedSprite.events:off(spriteChangeListener) end)
  end
  attachedSprite = nil
  spriteChangeListener = nil
end

local function syncSpriteBinding()
  if isJumpingFrame then return end
  local spr = app.activeSprite
  if spr == attachedSprite then
    if dlg then dlg:repaint() end
    return
  end

  detachSpriteListener()
  attachedSprite = spr
  lastSelectedTag = nil
  navStack = {}
  expandedNodes = {}
  refreshData(true)

  if spr then
    pcall(function()
      spriteChangeListener = spr.events:on("change", function()
        refreshData(false)
        clampScroll()
        if dlg then dlg:repaint() end
      end)
    end)
  end

  if dlg then dlg:repaint() end
end

--------------------------------------------------------------------------------
-- Ventana
--------------------------------------------------------------------------------
refreshTheme()
refreshData(true)

dlg = Dialog{
  title = "Grupos de Frames",
  onclose = function()
    -- IMPORTANTE: En "UI with multiple windows", Aseprite destruye ownDisplay ANTES de disparar onclose,
    -- haciendo que dlg.bounds devuelva la posicion centrada vieja. Por eso aqui NO leemos dlg.bounds
    -- y guardamos lastValidBounds capturado en vivo por el Timer / antes de cerrar.
    isClosing = true
    stopBoundsTimer()
    flushWindowPrefs()
    if _G.__GRUPOS_DE_FRAMES_DLG == dlg then
      _G.__GRUPOS_DE_FRAMES_DLG = nil
      _G.__GRUPOS_DE_FRAMES_SAVE = nil
    end
    detachSpriteListener()
    if siteChangeListener then
      pcall(function() app.events:off(siteChangeListener) end)
      siteChangeListener = nil
    end
    dlg = nil
  end
}

local initCanvasW = lastValidBounds and math.max(80, math.min(canvasW, lastValidBounds.width - 16)) or canvasW
local initCanvasH = lastValidBounds and math.max(60, math.min(canvasH, lastValidBounds.height - 32)) or canvasH

dlg:canvas{
  id = "grupos_canvas",
  width = initCanvasW,
  height = initCanvasH,
  hexpand = true,
  vexpand = true,
  onpaint = onPaint,
  onmousedown = onMouseDown,
  ondblclick = onDblClick,
  onmousemove = onMouseMove,
  onmouseup = onMouseUp,
  onmouseleave = onMouseLeave,
  onwheel = onWheel
}

pcall(function()
  siteChangeListener = app.events:on("sitechange", syncSpriteBinding)
end)

attachedSprite = nil
syncSpriteBinding()

-- Restaurar nodos desplegados y scroll si seguimos trabajando en el mismo sprite
local prevSession = _G.__GRUPOS_DE_FRAMES_SESSION
if prevSession and prevSession.sprite == attachedSprite then
  if type(prevSession.expandedNodes) == "table" then
    expandedNodes = {}
    for k, v in pairs(prevSession.expandedNodes) do
      if v then expandedNodes[k] = true end
    end
    rebuildVisibleRows()
  end
  if type(prevSession.scrollY) == "number" then
    scrollY = prevSession.scrollY
    clampScroll()
  end
end

_G.__GRUPOS_DE_FRAMES_DLG = dlg
_G.__GRUPOS_DE_FRAMES_SAVE = saveWindowStateBeforeClose
if lastValidBounds then
  dlg:show{ wait = false, autoscrollbars = false, bounds = lastValidBounds }
  pcall(function() dlg.bounds = lastValidBounds end)
else
  dlg:show{ wait = false, autoscrollbars = false }
end

-- Rastrear en vivo cuando el usuario arrastra la barra de titulo de la ventana (especialmente en Multiple Windows)
pcall(function()
  local ticks = 0
  boundsTimer = Timer{
    interval = 0.15,
    ontick = function()
      if isClosing or not dlg then
        stopBoundsTimer()
        return
      end
      ticks = ticks + 1
      if ticks >= 1 then
        isReadyForBounds = true
      end
      if captureLiveBounds() then
        boundsDirtyTicks = 2
      elseif boundsDirtyTicks > 0 then
        boundsDirtyTicks = boundsDirtyTicks - 1
        if boundsDirtyTicks == 0 then
          flushWindowPrefs()
        end
      end
    end
  }
  boundsTimer:start()
end)
