--[[ ManaHeal — WoW Forever
     En donjon, affiche la barre de mana du soigneur du groupe.
     Le soigneur est le membre qui a le rôle Soigneur. Si personne ne l'a, tous les
     membres d'une classe qui peut soigner sont affichés.
     - Après un sort payé en mana, une étincelle orange traverse la barre en 5 s : quand
       elle arrive au bout, la régénération reprend (règle des cinq secondes).
     - Quand il boit, l'icône de sa boisson apparaît à gauche de la barre avec un
       battement et 3 s de surbrillance, et le temps restant en cadran.
     - Mana bas (25 % et moins) : la barre bat doucement.
     Clic droit sur la barre (ou /manaheal) : la déverrouiller pour la glisser, puis la
     verrouiller. Hors donjon, déverrouillée, elle montre votre mana pour la placer.

     Le mana est une valeur secrète : jamais de calcul ni de comparaison dessus. On le
     passe tel quel à la barre, au texte, et aux courbes du jeu qui en tirent une
     transparence (mana bas, mana plein).
]]

local MANA = Enum and Enum.PowerType and Enum.PowerType.Mana or 0
local WIDTH, HEIGHT, GAP, ICON = 170, 20, 8, 24
-- Cadre et fond de la barre d'incantation du jeu, posés comme sur elle.
local BORDER_ATLAS, BACK_ATLAS = "UI-CastingBar-Frame", "UI-CastingBar-Background"
-- Cadre et masque des boutons de la barre d'action du jeu, pour l'icône de la boisson.
local ICON_FRAME_ATLAS, ICON_MASK_ATLAS = "UI-HUD-ActionBar-IconFrame", "UI-HUD-ActionBar-IconFrame-Mask"
-- Un sort de chaque famille, cherché par son nom : il couvre tous les rangs.
local DRINK_SPELLS = { 430, 1249906 } -- Boisson, « Nutritious Drink »
local UNITS = { "party1", "party2", "party3", "party4" }
local HEALER_CLASSES = { PRIEST = true, DRUID = true, PALADIN = true, SHAMAN = true }
local RULE = 5 -- règle des cinq secondes : pas de régénération pendant 5 s après un sort
local LOW = 0.25 -- part de mana sous laquelle la barre bat
local MANA_COLOR = { 0.25, 0.55, 1 }
local SMOOTH = Enum.StatusBarInterpolation and Enum.StatusBarInterpolation.ExponentialEaseOut
local FALLBACK_FILL = "Interface\\RaidFrame\\Raid-Bar-Hp-Fill"

local unlocked = false
local shown = {} -- unités affichées, dans l'ordre des barres
local casts = {} -- unité affichée -> heure de son dernier sort (false : aucun)

-- nil si la valeur est secrète.
local function plain(value)
    if issecretvalue and issecretvalue(value) then return nil end
    return value
end

-- Courbe du jeu : part de mana (0 à 1) -> transparence. nil sans l'API des courbes.
local function makeCurve(points)
    if not (C_CurveUtil and C_CurveUtil.CreateCurve and Enum.LuaCurveType and UnitPowerPercent) then return nil end
    local ok, curve = pcall(C_CurveUtil.CreateCurve)
    if not (ok and curve) then return nil end
    curve:SetType(Enum.LuaCurveType.Linear)
    for _, p in ipairs(points) do curve:AddPoint(p[1], p[2]) end
    return curve
end
local lowCurve = makeCurve({ { 0, 1 }, { LOW, 1 }, { LOW + 0.03, 0 }, { 1, 0 } })
local notFullCurve = makeCurve({ { 0, 1 }, { 0.99, 1 }, { 1, 0 } })

-- Transparence d'une région selon la part de mana de l'unité. Sans courbe, on calcule
-- nous-mêmes si le mana est lisible, sinon on cache.
local function alphaByMana(region, unit, curve, test)
    if curve and pcall(function() region:SetAlpha(UnitPowerPercent(unit, MANA, false, curve)) end) then
        return
    end
    local cur, max = plain(UnitPower(unit, MANA)), plain(UnitPowerMax(unit, MANA))
    region:SetAlpha(cur and max and max > 0 and test(cur / max) and 1 or 0)
end

local frame = CreateFrame("Frame", "ManaHealFrame", UIParent)
frame:SetSize(WIDTH, HEIGHT)
frame:SetPoint("CENTER", 0, -180)
frame:SetMovable(true)
frame:SetClampedToScreen(true)
frame:RegisterForDrag("LeftButton")
frame:EnableMouse(true) -- clic droit : verrouiller ou déverrouiller ; glisser une fois déverrouillée
frame:Hide()
local toggleLock -- plus bas, elle a besoin de refresh
frame:SetScript("OnDragStart", function(self)
    if unlocked then self:StartMoving() end
end)
frame:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    local point, _, relPoint, x, y = self:GetPoint()
    ManaHealDB.point = { point, relPoint, x, y }
end)
frame:SetScript("OnMouseUp", function(_, button)
    if button == "RightButton" then toggleLock() end
end)

-- Voile vert autour des barres tant qu'on peut les déplacer.
local moveHint = CreateFrame("Frame", nil, frame)
moveHint:SetPoint("TOPLEFT", -4, 4)
moveHint:SetPoint("BOTTOMRIGHT", 4, -4)
moveHint:SetFrameLevel(frame:GetFrameLevel() + 20)
moveHint:Hide()
local hintTex = moveHint:CreateTexture(nil, "OVERLAY")
hintTex:SetAllPoints()
hintTex:SetColorTexture(0.2, 0.9, 0.3, 0.25)

-- Animation de taille d'une région, de from à to.
local function scaleStep(group, from, to, duration, order, smoothing)
    local a = group:CreateAnimation("Scale")
    if a.SetScaleFrom then
        a:SetScaleFrom(from, from)
        a:SetScaleTo(to, to)
    else
        a:SetScale(to / from, to / from)
    end
    a:SetDuration(duration)
    a:SetOrder(order)
    a:SetSmoothing(smoothing)
end

local function alphaStep(group, from, to, duration, order, smoothing)
    local a = group:CreateAnimation("Alpha")
    a:SetFromAlpha(from)
    a:SetToAlpha(to)
    a:SetDuration(duration)
    a:SetOrder(order)
    a:SetSmoothing(smoothing or "NONE")
end

local function hasAtlas(name)
    return C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(name) ~= nil
end

-- Pose un atlas découpé en neuf : ses coins gardent leur taille d'origine et seuls les
-- bords s'étirent. L'atlas de la barre d'incantation est fait pour une barre plus
-- fine : étiré d'un bloc, ses bouts arrondis se déforment.
local function setSliced(texture, atlas)
    texture:SetAtlas(atlas)
    local info = C_Texture.GetAtlasInfo(atlas)
    if not (texture.SetTextureSliceMargins and info and info.height) then return end
    local m = math.max(1, math.floor(info.height / 2) - 1)
    if pcall(texture.SetTextureSliceMargins, texture, m, m, m, m) and Enum.UITextureSliceMode then
        pcall(texture.SetTextureSliceMode, texture, Enum.UITextureSliceMode.Stretched)
    end
end

-- Habillage de la barre d'incantation du jeu : son fond sous la barre, son cadre
-- au-dessus de tout le reste. Sans ces atlas, un fond noir et un filet noir.
local function skinBar(bar, levels)
    local back = bar:CreateTexture(nil, "BACKGROUND")
    back:SetAllPoints()
    if hasAtlas(BACK_ATLAS) then setSliced(back, BACK_ATLAS) else back:SetColorTexture(0, 0, 0, 0.6) end
    if not hasAtlas(BORDER_ATLAS) then
        local edge = bar:CreateTexture(nil, "BACKGROUND", nil, -1)
        edge:SetPoint("TOPLEFT", -1, 1)
        edge:SetPoint("BOTTOMRIGHT", 1, -1)
        edge:SetColorTexture(0, 0, 0, 1)
        return
    end
    local holder = CreateFrame("Frame", nil, bar)
    holder:SetAllPoints()
    holder:SetFrameLevel(bar:GetFrameLevel() + levels)
    local border = holder:CreateTexture(nil, "OVERLAY")
    setSliced(border, BORDER_ATLAS)
    border:SetPoint("TOPLEFT", -2, 2)
    border:SetPoint("BOTTOMRIGHT", 2, -2)
end

-- Icône de la boisson, à gauche de la barre : temps restant en cadran, un léger
-- battement, puis 3 s de surbrillance, quand l'unité s'assoit pour boire.
local function newDrinkIcon(bar)
    local icon = CreateFrame("Frame", nil, bar)
    icon:SetSize(ICON, ICON)
    icon:SetPoint("RIGHT", bar, "LEFT", -6, 0)
    icon:SetFrameLevel(bar:GetFrameLevel() + 5)
    icon:Hide()
    icon.tex = icon:CreateTexture(nil, "ARTWORK")
    icon.tex:SetAllPoints()
    icon.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    icon.cd = CreateFrame("Cooldown", nil, icon, "CooldownFrameTemplate")
    icon.cd:SetAllPoints()
    icon.cd:SetDrawEdge(false)
    icon.cd:SetHideCountdownNumbers(true) -- le temps restant s'écrit au-dessus de l'icône

    -- Cadre des boutons de la barre d'action du jeu, au-dessus du cadran. L'icône prend
    -- le masque qui va avec (coins arrondis). Sans ces atlas, le cadre des anciens boutons.
    local holder = CreateFrame("Frame", nil, icon)
    holder:SetAllPoints()
    holder:SetFrameLevel(icon.cd:GetFrameLevel() + 1)
    icon.time = holder:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    icon.time:SetPoint("BOTTOM", icon, "TOP", 0, 3)
    local frameArt = holder:CreateTexture(nil, "OVERLAY")
    if hasAtlas(ICON_FRAME_ATLAS) then
        frameArt:SetAtlas(ICON_FRAME_ATLAS)
        frameArt:SetAllPoints()
        if hasAtlas(ICON_MASK_ATLAS) then
            local mask = icon:CreateMaskTexture()
            mask:SetAtlas(ICON_MASK_ATLAS)
            mask:SetAllPoints(icon.tex)
            icon.tex:AddMaskTexture(mask)
        end
    else
        frameArt:SetTexture("Interface\\Buttons\\UI-Quickslot2")
        frameArt:SetSize(ICON * 62 / 36, ICON * 62 / 36)
        frameArt:SetPoint("CENTER")
    end

    icon.pulse = icon:CreateAnimationGroup()
    scaleStep(icon.pulse, 1, 1.6, 0.25, 1, "OUT")
    scaleStep(icon.pulse, 1.6, 1, 0.45, 2, "IN_OUT")

    -- Surbrillance des boutons du jeu, qui ondule puis s'éteint en 3 s.
    local shine = icon:CreateTexture(nil, "OVERLAY")
    shine:SetTexture("Interface\\Buttons\\ButtonHilight-Square")
    shine:SetBlendMode("ADD")
    shine:SetAllPoints()
    shine:SetAlpha(0)
    icon.flash = shine:CreateAnimationGroup()
    alphaStep(icon.flash, 0, 0.9, 0.2, 1, "OUT")
    alphaStep(icon.flash, 0.9, 0.4, 0.6, 2, "IN_OUT")
    alphaStep(icon.flash, 0.4, 0.9, 0.6, 3, "IN_OUT")
    alphaStep(icon.flash, 0.9, 0.4, 0.6, 4, "IN_OUT")
    alphaStep(icon.flash, 0.4, 0.9, 0.6, 5, "IN_OUT")
    alphaStep(icon.flash, 0.9, 0, 0.4, 6, "IN")
    return icon
end

local bars = {}
for i = 1, #UNITS + 1 do -- + vous, en test
    local bar = CreateFrame("StatusBar", nil, frame)
    bar:SetSize(WIDTH, HEIGHT)
    bar:SetPoint("TOPLEFT", 0, -(i - 1) * (HEIGHT + GAP))
    bar:SetStatusBarTexture(FALLBACK_FILL)
    bar:SetStatusBarColor(unpack(MANA_COLOR))
    bar:Hide()

    skinBar(bar, 4)

    -- Mana bas : une lueur qui bat sur la barre. Le cadre porte la transparence tirée du
    -- mana (secrète), la lueur porte le battement.
    bar.low = CreateFrame("Frame", nil, bar)
    bar.low:SetAllPoints()
    bar.low:SetFrameLevel(bar:GetFrameLevel() + 1)
    bar.low:SetAlpha(0)
    local glow = bar.low:CreateTexture(nil, "ARTWORK")
    glow:SetAllPoints()
    glow:SetColorTexture(0.55, 0.75, 1)
    glow:SetBlendMode("ADD")
    glow:SetAlpha(0)
    bar.lowPulse = glow:CreateAnimationGroup()
    bar.lowPulse:SetLooping("BOUNCE")
    alphaStep(bar.lowPulse, 0, 0.45, 0.9, 1, "IN_OUT")

    -- Étincelle de la règle des cinq secondes. Cachée à mana plein : rien à régénérer.
    bar.ticker = CreateFrame("Frame", nil, bar)
    bar.ticker:SetAllPoints()
    bar.ticker:SetFrameLevel(bar:GetFrameLevel() + 2)
    bar.spark = bar.ticker:CreateTexture(nil, "OVERLAY")
    bar.spark:SetTexture("Interface\\CastingBar\\UI-CastingBar-Spark")
    bar.spark:SetBlendMode("ADD")
    bar.spark:SetSize(12, HEIGHT * 1.8)
    bar.spark:SetVertexColor(1, 0.55, 0.15)
    bar.spark:Hide()

    -- Textes au-dessus de la lueur et de l'étincelle.
    local top = CreateFrame("Frame", nil, bar)
    top:SetAllPoints()
    top:SetFrameLevel(bar:GetFrameLevel() + 5)
    bar.percent = top:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    bar.percent:SetPoint("RIGHT", -5, 0)
    -- Icône du rôle Soigneur (la croix verte) devant le nom.
    local role = top:CreateTexture(nil, "OVERLAY")
    role:SetSize(HEIGHT - 6, HEIGHT - 6)
    role:SetPoint("LEFT", 4, 0)
    if hasAtlas("roleicon-tiny-healer") then
        role:SetAtlas("roleicon-tiny-healer")
    elseif hasAtlas("UI-LFG-RoleIcon-Healer") then
        role:SetAtlas("UI-LFG-RoleIcon-Healer")
    else
        role:SetTexture("Interface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES")
        role:SetTexCoord(20 / 64, 39 / 64, 1 / 64, 20 / 64)
    end
    bar.name = top:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    bar.name:SetPoint("LEFT", role, "RIGHT", 3, 0)
    bar.name:SetPoint("RIGHT", bar.percent, "LEFT", -5, 0)
    bar.name:SetJustifyH("LEFT")
    bar.name:SetWordWrap(false)

    bar.icon = newDrinkIcon(bar)
    bars[i] = bar
end

-- Remplissage des barres de vie du cadre de groupe, pour s'y assortir.
local function fillOf(healthBar)
    if not (healthBar and healthBar.GetStatusBarTexture) then return end
    local ok, tex = pcall(healthBar.GetStatusBarTexture, healthBar)
    if not (ok and tex) then return end
    local atlas = tex.GetAtlas and plain(tex:GetAtlas())
    if atlas and atlas ~= "" then return atlas end
    local file = plain(tex:GetTexture())
    if file and file ~= "" then return file end
end

local function groupFill()
    local candidates = {
        CompactPartyFrameMember1 and CompactPartyFrameMember1.healthBar,
        CompactRaidFrame1 and CompactRaidFrame1.healthBar,
        PartyMemberFrame1 and (PartyMemberFrame1.healthbar or PartyMemberFrame1.HealthBar),
    }
    for _, hb in pairs(candidates) do -- d'abord un cadre affiché
        if hb:IsVisible() then
            local fill = fillOf(hb)
            if fill then return fill end
        end
    end
    return fillOf(candidates[1]) or FALLBACK_FILL
end

local function applyFill()
    local fill = groupFill()
    for _, bar in ipairs(bars) do
        if bar.fill ~= fill and pcall(bar.SetStatusBarTexture, bar, fill) then
            bar.fill = fill
            bar:SetStatusBarColor(unpack(MANA_COLOR))
        end
    end
end

-- L'aura Boisson de l'unité, ou nil. En combat en donjon, le client refuse la lecture des
-- auras des autres (erreur ou valeurs secrètes) : on ne montre alors rien.
local function findDrink(unit)
    if C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret() then return nil end
    local names = {}
    for _, spellID in ipairs(DRINK_SPELLS) do
        local name = plain(C_Spell.GetSpellName(spellID))
        if name then names[name] = true end
    end
    for i = 1, 40 do
        local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, "HELPFUL")
        if not ok or not plain(aura) then return nil end
        local name = plain(aura.name)
        if name and names[name] then return aura end
    end
end

local function updateDrink(bar, unit)
    local icon = bar.icon
    local aura = findDrink(unit)
    if not aura then
        icon:Hide()
        icon.expiration = nil
        return
    end
    if not icon:IsShown() then -- il vient de s'asseoir
        icon.tex:SetTexture(plain(aura.icon) or C_Spell.GetSpellTexture(DRINK_SPELLS[1]))
        icon:Show()
        icon.pulse:Play()
        icon.flash:Play()
    end
    local duration, expiration = plain(aura.duration), plain(aura.expirationTime)
    if duration and expiration and duration > 0 then
        if icon.expiration ~= expiration then
            icon.expiration = expiration
            icon.cd:SetCooldown(expiration - duration, duration)
        end
    elseif icon.expiration then -- durée illisible : pas de cadran
        icon.expiration = nil
        icon.cd:Clear()
    end
    if icon.expiration then
        icon.time:SetFormattedText("%d s", math.ceil(math.max(0, icon.expiration - GetTime())))
    else
        icon.time:SetText("")
    end
end

-- Règle des cinq secondes : après un sort, l'étincelle traverse la barre en 5 s. Quand
-- elle arrive au bout, la régénération reprend.
-- Si le sort coûte du mana. Coût illisible (numéro de sort secret en combat, sort inconnu
-- de la base) : on se fie à la ressource affichée de l'unité, pour ne pas compter les
-- techniques en forme de félin ou d'ours.
local function costsMana(unit, spellID)
    spellID = plain(spellID)
    if spellID and C_Spell and C_Spell.GetSpellPowerCost then
        local ok, costs = pcall(C_Spell.GetSpellPowerCost, spellID)
        if ok and type(costs) == "table" then
            for _, c in ipairs(costs) do
                if plain(c.type) == MANA and ((plain(c.cost) or 0) > 0 or (plain(c.costPercent) or 0) > 0) then
                    return true
                end
            end
            return false -- gratuit, ou une autre ressource (énergie, rage)
        end
    end
    return plain(UnitPowerType(unit)) == MANA
end

local function onCast(unit, spellID)
    if casts[unit] ~= nil and costsMana(unit, spellID) then casts[unit] = GetTime() end
end

local function updateSpark(bar, unit, now)
    local cast, spark = casts[unit], bar.spark
    if not (cast and now - cast < RULE) then
        spark:Hide()
        return
    end
    spark:ClearAllPoints()
    spark:SetPoint("CENTER", bar, "LEFT", (now - cast) / RULE * WIDTH, 0)
    spark:Show()
end

local function update()
    for i, unit in ipairs(shown) do
        local bar = bars[i]
        bar:SetMinMaxValues(0, UnitPowerMax(unit, MANA))
        -- Le jeu fait glisser la barre (ease-out), valeur secrète comprise.
        local mana = UnitPower(unit, MANA)
        if not (SMOOTH and pcall(bar.SetValue, bar, mana, SMOOTH)) then bar:SetValue(mana) end
        if UnitPowerPercent and CurveConstants and CurveConstants.ScaleTo100 then
            bar.percent:SetFormattedText("%d %%", UnitPowerPercent(unit, MANA, false, CurveConstants.ScaleTo100))
        end
        alphaByMana(bar.low, unit, lowCurve, function(share) return share <= LOW end)
        alphaByMana(bar.ticker, unit, notFullCurve, function(share) return share < 0.99 end)
        updateDrink(bar, unit)
    end
end

-- Unités à afficher : les soigneurs par rôle, sinon par classe.
local function findHealers()
    local byRole, byClass = {}, {}
    for _, unit in ipairs(UNITS) do
        if UnitExists(unit) then
            if plain(UnitGroupRolesAssigned and UnitGroupRolesAssigned(unit)) == "HEALER" then
                byRole[#byRole + 1] = unit
            end
            local _, class = UnitClass(unit)
            class = plain(class)
            if class and HEALER_CLASSES[class] then byClass[#byClass + 1] = unit end
        end
    end
    return #byRole > 0 and byRole or byClass
end

local function refresh()
    local _, instanceType = IsInInstance()
    wipe(shown)
    if instanceType == "party" then
        for _, unit in ipairs(findHealers()) do shown[#shown + 1] = unit end
    end
    -- Déverrouillée sans rien à montrer : notre mana, pour avoir une barre à placer.
    if unlocked and #shown == 0 then shown[1] = "player" end
    frame:SetHeight(math.max(1, #shown) * (HEIGHT + GAP) - GAP) -- toutes les barres prennent le clic
    moveHint:SetShown(unlocked)
    for i, bar in ipairs(bars) do
        local unit = shown[i]
        if unit then
            bar.name:SetText((UnitName(unit)))
            casts[unit] = casts[unit] or false
            if not bar.lowPulse:IsPlaying() then bar.lowPulse:Play() end
        end
        bar:SetShown(unit ~= nil)
    end
    frame:SetShown(#shown > 0)
    applyFill()
    update()
end

-- Étincelle à chaque image ; mana et boisson relevés toutes les 0,2 s plutôt que sur
-- événement : le cadre caché ne coûte rien.
local elapsed = 0
frame:SetScript("OnUpdate", function(_, dt)
    local now = GetTime()
    for i, unit in ipairs(shown) do updateSpark(bars[i], unit, now) end
    elapsed = elapsed + dt
    if elapsed < 0.2 then return end
    elapsed = 0
    update()
end)

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("PLAYER_ROLES_ASSIGNED")
events:RegisterEvent("UNIT_NAME_UPDATE")
events:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
events:RegisterEvent("UNIT_SPELLCAST_CHANNEL_START")
events:SetScript("OnEvent", function(_, event, unit, _, spellID)
    if event == "UNIT_SPELLCAST_SUCCEEDED" or event == "UNIT_SPELLCAST_CHANNEL_START" then
        onCast(unit, spellID)
        return
    elseif event == "PLAYER_LOGIN" then
        ManaHealDB = ManaHealDB or {}
        local p = ManaHealDB.point
        if p then
            frame:ClearAllPoints()
            frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
        end
    end
    refresh()
    -- Le style du cadre de groupe peut être posé un peu après (autre addon) : on le recopie.
    C_Timer.After(1, applyFill)
end)

function toggleLock()
    unlocked = not unlocked
    refresh()
    print("|cff40b0ffManaHeal|r : " .. (unlocked
        and "barre déverrouillée, glissez-la puis clic droit (ou /manaheal) pour la verrouiller."
        or "barre verrouillée."))
end

SLASH_MANAHEAL1 = "/manaheal"
SlashCmdList.MANAHEAL = toggleLock
