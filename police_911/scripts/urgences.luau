--!strict
-- Urgences : quatre contacts dans le téléphone, « Police » (l'ancien « 911 »), « Ambulance », « Mechanic » et
-- « Fire Department ». Images rondes : lib/services_911/*.png.
-- Ambulance, dépanneuse et pompiers : patrouilles.luau, export « patrouilles.service » (ils viennent, attendent, repartent).
-- L'appeler prévient le service ; une notification du jeu annonce le départ. On ne touche plus au
-- téléphone après l'appel (26/12 : le refermer le faisait ressortir en boucle), le joueur le range lui-même.
-- La police est prévenue dès l'appel (patrouilles.luau, export « patrouilles.secours ») : une voiture
-- de la juridiction arrive sirène allumée et interpelle les suspects avec la tâche d'arrestation du jeu.
-- Suspects : les personnes à moins de 80 m qui se battent avec vous ou vous ont blessé.
-- Script VISE (Luau). GPL-3.0-or-later.

local function log(m: string)
    vise.log("urgences: " .. m)
end
if not vise.native.available() then
    return
end
local function appel(nom: string, sig: string, ...: any): (boolean, ...any)
    return pcall(vise.native.call, nom, sig, ...)
end

local ICONE = "0x355BE8B48B1A4C62" -- icône de l'appli 911 de PedWanted911
local PORTEE = 80.0
local AUCUN = string.rep("\0", 16)

local phone = (vise :: any).gameui and (vise :: any).gameui.phone
type Fiche = { nom: string, service: string?, image: string?, icone: string?, id: number?, refuse: boolean, attente: number }
local fiches: { Fiche } = {
    { nom = "Police", image = "police_sigle", refuse = false, attente = 0 },
    { nom = "Ambulance", service = "ambulance", image = "ambulance_sigle", refuse = false, attente = 0 },
    -- Masqué volontairement (26/12) ; retirer les tirets pour le remettre.
    -- { nom = "Mechanic", service = "depanneuse", refuse = false, attente = 0 },
    { nom = "Fire Department", service = "pompiers", image = "fire_sigle", refuse = false, attente = 0 },
}

local function joueur(): string?
    local ok, p = appel("PLAYER::PLAYER_PED_ID", "->h")
    if ok and type(p) == "string" and p ~= AUCUN then
        return p
    end
    return nil
end

local function position(e: string): (number?, number?, number?)
    local ok, x, y, z = appel("ENTITY::GET_ENTITY_COORDS", "h,b->v3", e, true)
    if ok and type(x) == "number" then
        return x, y, z
    end
    return nil, nil, nil
end

local function autour(ped: string): { string }
    local res: { string } = {}
    local sortie = buffer.create(16)
    if not appel("PED::GET_PED_NEARBY_PEDS", "h,buf,i32->", ped, sortie, -1) then
        return res
    end
    local adresse = buffer.readu32(sortie, 0) + buffer.readu32(sortie, 4) * 0x100000000
    if adresse == 0 then
        return res
    end
    local tete = vise.memory.read(adresse, 16)
    if tete == nil then
        return res
    end
    local capacite = math.clamp(buffer.readu32(tete, 12), 0, 128)
    local contenu = vise.memory.read(adresse, 8 + 16 * (capacite + 1))
    if contenu == nil then
        return res
    end
    local i = 8
    while i + 16 <= buffer.len(contenu) do
        local h = buffer.readstring(contenu, i, 16)
        if h ~= AUCUN and h ~= ped then
            table.insert(res, h)
        end
        i += 16
    end
    return res
end

local GROUPE_POLICE = 0xA49E591C
local function suspects(ped: string): { string }
    local liste: { string } = {}
    local jx, jy, jz = position(ped)
    if jx == nil then
        return liste
    end
    for _, p in autour(ped) do
        local _, mort = appel("PED::IS_PED_DEAD_OR_DYING", "h,b->b", p, true)
        local _, groupe = appel("PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", p)
        if mort ~= true and groupe ~= GROUPE_POLICE then
            local x, y, z = position(p)
            if x ~= nil and math.sqrt((x - jx) ^ 2 + ((y :: number) - (jy :: number)) ^ 2 + ((z :: number) - (jz :: number)) ^ 2) < PORTEE then
                local _, combat = appel("PED::IS_PED_IN_COMBAT", "h,h->b", p, ped)
                local _, blesse = appel("ENTITY::HAS_ENTITY_BEEN_DAMAGED_BY_ENTITY", "h,h,b,b->b", ped, p, true, true)
                if combat == true or blesse == true then
                    table.insert(liste, p)
                end
            end
        end
    end
    return liste
end

local function prevenir_police()
    local ped = joueur()
    if ped == nil then
        return
    end
    local x, y, z = position(ped)
    if x == nil then
        return
    end
    local s = suspects(ped)
    log(string.format("appel au 911 : %d suspect(s) autour", #s))
    if vise.exports.has("patrouilles.secours") then
        local ok, vient = pcall(vise.exports.call, "patrouilles.secours", x, y, z, s)
        log(if ok and vient == true then "police en route" else "aucune unité disponible")
    else
        log("patrouilles.luau absent : personne à envoyer")
    end
end

local function appeler_service(cle: string)
    if not vise.exports.has("patrouilles.service") then
        log("patrouilles.luau absent : personne à envoyer")
        return
    end
    local ok, vient = pcall(vise.exports.call, "patrouilles.service", cle)
    if ok and vient ~= true then
        pcall((vise :: any).gameui.notice, "tip", "They are already on their way.", "", nil, 6)
    end
    log(string.format("appel %s : %s", cle, if ok and vient == true then "demandé" else "déjà en chemin ou refusé"))
end

local function ajouter_contact(f: Fiche)
    if f.id ~= nil or f.refuse or phone == nil or type(phone.contact_add) ~= "function" then
        return
    end
    if f.icone == nil and f.image ~= nil then
        local oki, cle, raison = pcall((vise :: any).gameui.picture_load, "lib/services_911/" .. f.image .. ".png", "svc911_" .. f.image)
        if oki and type(cle) == "string" then
            f.icone = cle
        elseif oki and type(raison) == "string" and string.find(raison, "unavailable", 1, true) then
            return -- images pas encore prêtes : on réessaie
        else
            f.icone = if f.service == nil then ICONE else nil
            f.image = nil -- contact sans image propre plutôt que pas de contact
            log("image refusée pour " .. f.nom .. " : " .. tostring(if oki then raison else cle))
        end
    end
    local ok, id, why = pcall(phone.contact_add, f.nom, nil, f.icone, nil, false) -- pas d'écran d'appel préparé : il rouvrait le téléphone
    if ok and type(id) == "number" and id > 0 then
        f.id = id
        log("contact " .. f.nom .. " ajouté au téléphone")
    elseif ok and type(why) == "string" and string.find(why, "unavailable", 1, true) then
        return -- téléphone pas encore prêt : on réessaie
    else
        f.refuse = true
        log("contact " .. f.nom .. " refusé : " .. tostring(if ok then why else id))
    end
end

local chrono = 0.0
vise.on_tick(function(dt: number)
    chrono += dt
    if chrono >= 2.0 then
        chrono = 0
        for _, f in fiches do
            ajouter_contact(f)
        end
    end
    -- Le joueur choisit un contact (ou son action Appeler).
    for _, f in fiches do
        f.attente = math.max(0, f.attente - dt)
        if f.id ~= nil then
            local okp, ev = pcall(phone.contact_poll, f.id)
            local genre = if okp and type(ev) == "table" and type(ev.kind) == "string" then ev.kind else "none"
            if genre ~= "none" then
                log("événement du contact " .. f.nom .. " : " .. genre)
            end
            if (genre == "select" or genre == "call") and f.attente <= 0 then
                f.attente = if f.service == nil then 20 else 5
                pcall(phone.call_end) -- annule tout écran d'appel en attente
                if f.service ~= nil then
                    appeler_service(f.service)
                else
                    prevenir_police()
                end
            end
        end
    end
end)

vise.on_unload(function()
    if phone ~= nil then
        for _, f in fiches do
            if f.id ~= nil then
                pcall(phone.contact_remove, f.id)
            end
        end
    end
end)

log("prêt : contacts Police, Ambulance et Fire Department")
