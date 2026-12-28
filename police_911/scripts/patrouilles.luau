--!strict
-- Patrouilles : quelques policiers en plus dans le monde (à pied et en voiture), sans en mettre à
-- chaque coin de rue.
-- Cohérence avec les juridictions : le script ne choisit jamais lui-même un uniforme. Il note les
-- policiers que le jeu fait apparaître autour de vous (modèle + juridiction où ils se trouvent), et
-- ne fait apparaître dans une juridiction que des modèles que le jeu y a déjà mis. Tant qu'aucun
-- policier n'a été vu dans la juridiction où vous êtes, il n'ajoute personne.
-- À pied : hors de votre vue, sur un trottoir, à 120-180 m ; ils se promènent.
-- En voiture : même principe sur une route, à 150-220 m ; la voiture et son conducteur sont pris
-- ensemble à ce que le jeu fait déjà rouler dans la juridiction ; elle roule au hasard.
-- Tout est rendu au jeu au-delà de 300 m (350 m pour les voitures).
-- Appel au 911 (contact « 911 » du téléphone, script urgences.luau, 21/12) : une voiture de la juridiction
-- vient sirène allumée, le policier descend et procède à l'interpellation des suspects avec la tâche
-- d'arrestation du jeu (TASK_ARREST_PED) : c'est le jeu qui choisit comment (sommation, taser, menottes…).
-- Sans voiture de police connue ici, le policier du jeu le plus proche est envoyé.
-- Script VISE (Luau). GPL-3.0-or-later.

local NpcDirector = require("npc_director")
local troupe = NpcDirector.Director.new({ default_cleanup_mode = "release" })

local function log(m: string)
    vise.log("patrouilles: " .. m)
end

local function appel(nom: string, sig: string, ...: any): (boolean, ...any)
    return pcall(vise.native.call, nom, sig, ...)
end

-- Réglages --------------------------------------------------------------------------------------
local MAX_A_PIED = 2 -- patrouilles ajoutées en même temps, au plus
local ATTENTE_APPARITION = 40.0 -- s entre deux ajouts
local MAX_EN_VOITURE = 1
local ATTENTE_VOITURE = 60.0 -- s entre deux voitures
local VOITURE_MIN = 150.0 -- m
local VOITURE_MAX = 220.0 -- m
local VOITURE_RENDUE = 350.0 -- m
local VITESSE_RONDE = 12.0 -- m/s (≈ 43 km/h) : une ronde, pas une course
local STYLE_RONDE = 786603 -- conduite normale, respecte le code
local DISTANCE_MIN = 120.0 -- m
local DISTANCE_MAX = 180.0 -- m
local DISTANCE_RENDUE = 300.0 -- m : au-delà, la patrouille est rendue au jeu
local MODELE_SECOURS = "0x905A787467808668" -- s_m_x_vc_policedispatch_00 (celui du mod Police)
local VITESSE_SECOURS = 24.0 -- m/s, appel au 911
local GROUPE_POLICE = 0xA49E591C -- groupe de relations « COP »
local AUCUN = string.rep("\0", 16)

-- Services appelés depuis le téléphone (26/12) : ils viennent dans leur véhicule, attendent, puis repartent.
-- Ce que fait l'équipage sur place viendra plus tard. Modèles du jeu, code calculé d'après leur nom.
type Service = { nom: string, voitures: { string }, equipage: { string }, sirene: boolean, vitesse: number, variantes: { number }?, piece: number?, role: ("soins" | "feu")? }
local MECANO = "0x203B84A16BA6BC77" -- s_m_x_aa_genmechanic_00 (26/12 : un dépanneur, plus de remorquage)
local SERVICES: { [string]: Service } = {
    ambulance = {
        nom = "ambulance", role = "soins", sirene = true, vitesse = 22.0,
        -- 26/12 : le véhicule et le personnage choisis en jeu.
        voitures = { "0x3B0670BEA7102573" }, -- ambulance
        equipage = { "0x6134999300302880", "0x6134999300302880" }, -- s_f_x_aa_emt_00
    },
    depanneuse = {
        nom = "mechanic", sirene = false, vitesse = 16.0,
        voitures = { "0x3F0D910B190DB6FC" }, -- towtruck : Yankee (1980), qui sert aussi de camion de livraison (oranges…)
        -- Ses 13 variantes d'usine ; la bonne est celle qui porte la barre de gyrophares (« Siren Roofbar1 2 »).
        variantes = { 0xC9BD063C, 0x7CA87402, 0x689467FE, 0xA2B88B4D, 0x0BC580F5, 0x61F6022A, 0xACB622E5, 0x938581E5,
            0x13391A09, 0x41E1775D, 0xA2D2ECC9, 0xFFBA5E01, 0x471963A4 },
        piece = 0xB7EC0DD7,
        equipage = { MECANO },
    },
    pompiers = {
        nom = "fire truck", role = "feu", sirene = true, vitesse = 20.0,
        voitures = { "0x9F174535F0776A5B" }, -- firetruk2
        equipage = { "0x5005C24D8BA94635", "0x49CBEA11ECC603FC" }, -- s_m_x_mc / _vd_firefighteruniform_00
    },
}
-- Voitures de police : modèle ordinaire + préréglage « police » du jeu (livrée et gyrophares).
local PREREGLAGES: { [string]: number } = {
    ["0xBF0A70C52349C98F"] = 0x8BDE041C, -- stanierg2
    ["0xE72C86983FEF4C16"] = 0x25A217E7, -- lowline
    ["0xAB8A9425D879B1C4"] = 0xB6213FB3, -- montagne
    ["0x006FB8715D528CAE"] = 0x845C4327, -- buffalo6
    ["0x0969E976D376E60B"] = 0x82D4A58C, -- landstalker2
    ["0x090032E09079F6FE"] = 0x272B583F, -- bison1800
    ["0x1E4C5B339626C217"] = 0x829DF565, -- gauntlet4
}
-- Ce que le jeu a déjà fait rouler, relevé dans le journal (26/12), par juridiction : un appel aboutit même si
-- aucune voiture de police n'a encore été croisée. Juridiction absente d'ici : celle de Vice City.
local VICE_CITY = 0x53D45990
local CONNUES: { [number]: { string } } = {
    [0x53D45990] = { "0xBF0A70C52349C98F|0x905A787467808668", "0xE72C86983FEF4C16|0x905A787467808668", "0xAB8A9425D879B1C4|0x905A787467808668" },
    [0x57F0D646] = { "0xBF0A70C52349C98F|0x14D45C85EF35F23E", "0xBF0A70C52349C98F|0xCD6DE0990EEE91C2" },
    [0x439D2706] = { "0xAB8A9425D879B1C4|0x48FA43A3052A9F80", "0xE72C86983FEF4C16|0x48FA43A3052A9F80" },
    [0x14B57221] = { "0x006FB8715D528CAE|0x350EEC4E368CD615" },
    [0x0812EE80] = { "0x0969E976D376E60B|0x350EEC4E368CD615" },
    [0x93F4EB89] = { "0x090032E09079F6FE|0x96146F1CA3588219", "0xBF0A70C52349C98F|0x21ADA89B44B3B02C" },
    [0x78A5CFCD] = { "0x090032E09079F6FE|0x291D791AC94A7815", "0xBF0A70C52349C98F|0xABF1E9208E7F21EA" },
}
local ESSAIS_SERVICE = 4 -- autres points de route essayés avant de renoncer
local ATTENTE_SUR_PLACE = 10.0 -- s sur place sans rien à faire, puis départ

local function annoncer(texte: string)
    local ok, id = pcall(function()
        return (vise :: any).gameui.notice("tip", texte, "", nil, 6)
    end)
    log("annonce : " .. texte .. (if ok and id then "" else " (refusée)"))
end

-- Outils ----------------------------------------------------------------------------------------
local function joueur(): string?
    local ok, ped = appel("PLAYER::PLAYER_PED_ID", "->h")
    if ok and type(ped) == "string" and ped ~= AUCUN then
        return ped
    end
    return nil
end

local function existe(h: string): boolean
    local _, e = appel("ENTITY::DOES_ENTITY_EXIST", "h->b", h)
    return e == true
end

local function position(e: string): (number?, number?, number?)
    local ok, x, y, z = appel("ENTITY::GET_ENTITY_COORDS", "h,b->v3", e, true)
    if ok and type(x) == "number" then
        return x, y, z
    end
    return nil, nil, nil
end

local function distance(a: string, b: string): number
    local ax, ay, az = position(a)
    local bx, by, bz = position(b)
    if ax == nil or ay == nil or az == nil or bx == nil or by == nil or bz == nil then
        return math.huge
    end
    return math.sqrt((ax - bx) ^ 2 + (ay - by) ^ 2 + (az - bz) ^ 2)
end

local function en_vehicule(p: string): boolean
    local ok, v = appel("PED::IS_PED_IN_ANY_VEHICLE", "h,b,b,b->b", p, false, false, false)
    return ok and v == true
end

-- Personnages autour du joueur (même lecture que police.luau : tableau du jeu lu sans risque).
local function liste_autour(nom: string, sig: string, ped: string, ...: any): { string }
    local res: { string } = {}
    local sortie = buffer.create(16)
    local ok = appel(nom, sig, ped, sortie, ...)
    if not ok then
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
        if h ~= AUCUN and h ~= ped and existe(h) then
            table.insert(res, h)
        end
        i += 16
    end
    return res
end

local function juridiction_ici(x: number, y: number, z: number): number?
    local ok, j = appel("LAW::_GET_JURISDICTION_AT_COORDS", "v3->u32", x, y, z)
    if ok and type(j) == "number" then
        return j
    end
    return nil
end

local modele_signale = false
local function modele(p: string): string?
    local ok, m = appel("ENTITY::GET_ENTITY_MODEL", "h->u64", p)
    if not ok then
        return nil
    end
    if type(m) == "string" and #m > 2 then
        local norme = string.gsub(string.upper(m), "^0X", "0x")
        return norme
    end
    if not modele_signale then
        modele_signale = true
        log("modèle illisible (" .. type(m) .. " " .. tostring(m) .. ")")
    end
    return nil -- un nombre perdrait la précision d'un hachage 64 bits : on ne s'en sert pas
end

local function autour(ped: string): { string }
    return liste_autour("PED::GET_PED_NEARBY_PEDS", "h,buf,i32->", ped, -1)
end

local function vehicules_autour(ped: string): { string }
    return liste_autour("PED::GET_PED_NEARBY_VEHICLES", "h,buf->", ped)
end

-- Véhicules autour d'un point ; nil si la lecture échoue.
local function vehicules_pres(x: number, y: number, z: number): { string }?
    local ok, lot = appel("ITEMSETS::CREATE_ITEMSET", "b->i32", true)
    if not ok or type(lot) ~= "number" or lot < 0 then
        return nil
    end
    local l: { string } = {}
    local ok2, n = appel("ENTITY::_GET_ENTITIES_NEAR_POINT", "v3,f32,i32,i32->i32", x, y, z, 18.0, lot, 2)
    if ok2 and type(n) == "number" then
        for i = 0, math.min(n, 40) - 1 do
            local ok3, objet = appel("ITEMSETS::GET_INDEXED_ITEM_IN_ITEMSET", "i32,i32->i32", i, lot)
            if ok3 and type(objet) == "number" then
                local ok4, h = appel("MISC::_GET_VEHICLE_FROM_INDEXED_ITEM", "i32->h", objet)
                if ok4 and type(h) == "string" and h ~= AUCUN and existe(h) then
                    table.insert(l, h)
                end
            end
        end
    end
    appel("ITEMSETS::DESTROY_ITEMSET", "i32->", lot)
    return if ok2 then l else nil
end

local function conducteur(v: string): string?
    local ok, c = appel("VEHICLE::GET_PED_IN_VEHICLE_SEAT", "h,i32->h", v, -1)
    if ok and type(c) == "string" and c ~= AUCUN and existe(c) then
        return c
    end
    return nil
end

-- Pompiers et ambulanciers sont dans le même groupe que la police : ce ne sont pas des policiers pour autant (vu le 26/12).
local SECOURISTES: { [string]: boolean } = {
    ["0xBB49149E2D33CDE9"] = true, -- cs_fire_marshal
    ["0x6134999300302880"] = true, -- s_f_x_aa_emt_00
    ["0x8EB4DCF5D5E5A2D4"] = true, -- s_f_x_aa_medicalstaff_00
    ["0xEA63208E69650EA6"] = true, -- s_f_x_kc_firefighteruniform_00
    ["0x76EF40ED37876C83"] = true, -- s_f_x_lc_firefighteruniform_00
    ["0x11EA70952F917798"] = true, -- s_f_x_lx_firefighteruniform_00
    ["0x9D736B0EDABBE761"] = true, -- s_f_x_mc_firefighteruniform_00
    ["0x3C3E8979E6DCF578"] = true, -- s_f_x_pg_firefighterstation_00
    ["0x186203F95F2451F4"] = true, -- s_f_x_vd_firefighteruniform_00
    ["0x903978ED51A7B94A"] = true, -- s_m_x_aa_emt_00
    ["0x7462BBDCEB2B8C3B"] = true, -- s_m_x_aa_medicalstaff_00
    ["0xA2102BF0222CBD53"] = true, -- s_m_x_kc_firefighteruniform_00
    ["0x77914D6049C65520"] = true, -- s_m_x_lc_firefighteruniform_00
    ["0x843D186ECA62B2BD"] = true, -- s_m_x_lx_firefighteruniform_00
    ["0x5005C24D8BA94635"] = true, -- s_m_x_mc_firefighteruniform_00
    ["0x77E7CCF7EC1C5915"] = true, -- s_m_x_pg_firefighterstation_00
    ["0x49CBEA11ECC603FC"] = true, -- s_m_x_vd_firefighteruniform_00
}
local function est_policier(p: string): boolean
    local m = modele(p)
    if m ~= nil and SECOURISTES[m] then
        return false
    end
    local _, g = appel("PED::GET_PED_RELATIONSHIP_GROUP_HASH", "h->u32", p)
    return g == GROUPE_POLICE
end

-- Ce que le jeu a mis comme policiers, par juridiction --------------------------------------------
local vus: { [number]: { [string]: boolean } } = {}
local vus_voitures: { [number]: { [string]: boolean } } = {} -- "voiture|conducteur"
local nos_patrouilles: { [string]: boolean } = {}
type Ronde = { flic: string, voiture: string }
local nos_voitures: { Ronde } = {}

local function est_a_nous(p: string): boolean
    if nos_patrouilles[p] then
        return true
    end
    for _, r in nos_voitures do
        if r.flic == p or r.voiture == p then
            return true
        end
    end
    return false
end

local function noter(table_vus: { [number]: { [string]: boolean } }, x: number, y: number, z: number, cle: string, quoi: string)
    local j = juridiction_ici(x, y, z)
    if j == nil then
        return
    end
    local liste = table_vus[j]
    if liste == nil then
        liste = {}
        table_vus[j] = liste
    end
    if not liste[cle] then
        liste[cle] = true
        log(string.format("juridiction 0x%08X : %s %s noté", j, quoi, cle))
    end
end

local function noter_policiers(ped: string)
    for _, p in autour(ped) do
        if not est_a_nous(p) and est_policier(p) and not en_vehicule(p) then
            local m = modele(p)
            local x, y, z = position(p)
            if m ~= nil and x ~= nil and y ~= nil and z ~= nil then
                noter(vus, x, y, z, m, "policier à pied")
            end
        end
    end
    for _, v in vehicules_autour(ped) do
        local c = conducteur(v)
        if c ~= nil and not est_a_nous(v) and est_policier(c) then
            local mv, mc = modele(v), modele(c)
            local x, y, z = position(v)
            if mv ~= nil and mc ~= nil and PREREGLAGES[mv] ~= nil and x ~= nil and y ~= nil and z ~= nil then
                noter(vus_voitures, x, y, z, mv .. "|" .. mc, "voiture de police")
            end
        end
    end
end

local function choisir_modele(j: number, table_vus: { [number]: { [string]: boolean } }?): string?
    local liste = (table_vus or vus)[j]
    if liste == nil then
        return nil
    end
    local choix: { string } = {}
    for m in liste do
        table.insert(choix, m)
    end
    if #choix == 0 then
        return nil
    end
    return choix[math.random(1, #choix)]
end

-- Point de trottoir hors de votre vue -------------------------------------------------------------
local function point_trottoir(x: number, y: number, z: number): (number?, number?, number?)
    local sortie = buffer.create(16)
    for _, drapeaux in { 13, 12 } do -- trottoir seulement, pas d'intérieur ni d'eau ; puis sans « trottoir »
        local ok, trouve = appel("PATH::GET_SAFE_COORD_FOR_PED", "v3,b,buf,i32->b", x, y, z, true, sortie, drapeaux)
        if ok and trouve == true then
            local sx, sy, sz = buffer.readf32(sortie, 0), buffer.readf32(sortie, 4), buffer.readf32(sortie, 8)
            if math.abs(sx - x) < 60 and math.abs(sy - y) < 60 then
                return sx, sy, sz
            end
        end
    end
    return nil, nil, nil
end

local function visible(x: number, y: number, z: number): boolean
    local ok, v = appel("CAMERA::IS_SPHERE_VISIBLE", "v3,f32->b", x, y, z + 1.0, 2.0)
    return ok and v == true
end

local en_cours = false

local function ajouter(ped: string)
    local px, py, pz = position(ped)
    if px == nil or py == nil or pz == nil then
        return
    end
    local j = juridiction_ici(px, py, pz)
    if j == nil then
        return
    end
    local m = choisir_modele(j)
    if m == nil then
        return -- aucun policier vu ici : on n'invente pas
    end
    for _ = 1, 6 do
        local angle = math.random() * math.pi * 2
        local d = DISTANCE_MIN + math.random() * (DISTANCE_MAX - DISTANCE_MIN)
        local sx, sy, sz = point_trottoir(px + math.cos(angle) * d, py + math.sin(angle) * d, pz)
        if sx ~= nil and sy ~= nil and sz ~= nil and not visible(sx, sy, sz)
            and juridiction_ici(sx, sy, sz) == j then
            en_cours = true
            troupe:spawn_async({
                model = m, x = sx, y = sy, z = sz, heading = math.random(0, 359),
                snap_ground = true, mission_entity = true, behavior = "wander", wander_radius = 150,
                loadout = NpcDirector.LOADOUTS.POLICE_OFFICER,
            }, function(flic: string?, err: string?)
                en_cours = false
                if flic == nil then
                    log("apparition ratée : " .. tostring(err))
                    return
                end
                nos_patrouilles[flic] = true
                log(string.format("patrouille ajoutée (%s, juridiction 0x%08X)", m, j))
            end)
            return
        end
    end
end

-- Voiture de patrouille ------------------------------------------------------------------------
-- Étapes : point de route hors de vue -> modèle chargé -> voiture créée (le jeu ne rend pas sa poignée) -> on la
-- retrouve à cet endroit même (comme dans Rivals) -> conducteur créé à côté -> il part en ronde.
type Secours = { x: number, y: number, z: number, suspects: { string }, essais: number, cible: string? } -- cible : ce qu'on vient voir, si ce n'est pas vous
type Trajet = { x: number, y: number, z: number, suivi: number? }
type Commande = {
    etape: "charge" | "cree" | "equipage" | "cherche",
    attente: number, voiture_m: string, flic_m: string, j: number,
    x: number, y: number, z: number, cap: number, flic: string?, secours: Secours?,
    avant: { [string]: boolean }, voiture: string?, -- véhicules déjà là avant la création ; la nôtre
    service: Service?, essais: number?, passager: string?, passager_demande: boolean?, passager_fini: boolean?,
    variante: number?, variante_t: number?, habille: boolean?,
}
type Demande = { service: Service?, secours: Secours?, essais: number, attente: number }
local file_services: { Demande } = {} -- appels en attente : un seul véhicule est créé à la fois
type Course = {
    service: Service, voiture: string, equipe: { string }, x: number, y: number, z: number,
    etape: "route" | "place", attente: number, immobile: number, px: number, py: number, suivi: number?,
    mieux: number?, bloque: number?, -- distance la plus courte atteinte, et depuis quand elle ne baisse plus
    -- sur place :
    action: string?, t: number, dehors: boolean?, vus: { [string]: boolean },
    patient: string?, loin: number?, autre: boolean?,
}
local courses: { Course } = {}
-- Interventions en cours (appels au 911).
type Intervention = {
    flic: string, voiture: string?, secours: Secours, etape: "route" | "descend" | "interpelle" | "enquete" | "fin" | "retour",
    attente: number, suspect: string?, but: Trajet?, immobile: number?, px: number?, py: number?, vu: number?,
}
local interventions: { Intervention } = {}
local commande: Commande? = nil

local function point_route(x: number, y: number, z: number): (number?, number?, number?, number?)
    local pos = buffer.create(16)
    local cap = buffer.create(16)
    local ok, trouve = appel("PATH::GET_CLOSEST_VEHICLE_NODE_WITH_HEADING", "v3,buf,buf,i32->b", x, y, z, pos, cap, 1)
    if ok and trouve == true then
        local rx, ry, rz = buffer.readf32(pos, 0), buffer.readf32(pos, 4), buffer.readf32(pos, 8)
        if math.abs(rx - x) < 80 and math.abs(ry - y) < 80 then
            local c = buffer.readf32(cap, 0)
            if c ~= c then
                c = 0
            elseif math.abs(c) > 6.3 then
                c = math.rad(c)
            end
            return rx, ry, rz, c
        end
    end
    return nil, nil, nil, nil
end

local function liberer_modeles(c: Commande)
    appel("STREAMING::SET_MODEL_AS_NO_LONGER_NEEDED", "u64->", c.voiture_m)
end

local function rendre_vehicule(v: string)
    if existe(v) then
        appel("ENTITY::SET_ENTITY_AS_NO_LONGER_NEEDED", "buf->", buffer.fromstring(v))
    end
end

local function commander_voiture(ped: string, secours: Secours?): boolean
    local px, py, pz = position(ped)
    if px == nil or py == nil or pz == nil then
        return false
    end
    local j = juridiction_ici(px, py, pz)
    if j == nil then
        return false
    end
    local paire = choisir_modele(j, vus_voitures)
    if paire == nil and secours ~= nil then
        local l = CONNUES[j] or CONNUES[VICE_CITY]
        paire = l[math.random(1, #l)]
    end
    if paire == nil then
        return false -- ronde : aucune voiture de police vue ici, on n'invente pas
    end
    local sep = string.find(paire, "|", 1, true)
    if sep == nil then
        return false
    end
    local dmin, dmax = VOITURE_MIN, VOITURE_MAX
    if secours ~= nil then
        dmin, dmax = 90.0, 160.0 -- un appel : la voiture la plus proche possible, hors de vue
    end
    local vm, fm = string.sub(paire, 1, sep - 1), string.sub(paire, sep + 1)
    for _ = 1, if secours ~= nil then 12 else 6 do
        local angle = math.random() * math.pi * 2
        local d = dmin + math.random() * (dmax - dmin)
        local rx, ry, rz, cap = point_route(px + math.cos(angle) * d, py + math.sin(angle) * d, pz)
        if rx ~= nil and ry ~= nil and rz ~= nil and cap ~= nil and not visible(rx, ry, rz)
            and (secours ~= nil or juridiction_ici(rx, ry, rz) == j) then
            appel("STREAMING::REQUEST_MODEL", "u64->", vm)
            commande = { etape = "charge", attente = 0, voiture_m = vm, flic_m = fm, j = j,
                x = rx, y = ry, z = rz, cap = cap, flic = nil, secours = secours, avant = {}, voiture = nil }
            return true
        end
    end
    return false
end

-- Un service : comme la voiture du 911, avec son propre modèle. false si aucun point de route ne convient.
local function commander_service(ped: string, d: Demande, s: Service): boolean
    local px, py, pz = position(ped)
    if px == nil or py == nil or pz == nil then
        return false
    end
    for _ = 1, 12 do
        local angle = math.random() * math.pi * 2
        local dist = 90.0 + math.random() * 70.0
        local rx, ry, rz, cap = point_route(px + math.cos(angle) * dist, py + math.sin(angle) * dist, pz)
        if rx ~= nil and ry ~= nil and rz ~= nil and cap ~= nil and not visible(rx, ry, rz)
            and (rx - px) ^ 2 + (ry - py) ^ 2 > 60 * 60 then
            local vm = s.voitures[math.random(1, #s.voitures)]
            appel("STREAMING::REQUEST_MODEL", "u64->", vm)
            commande = { etape = "charge", attente = 0, voiture_m = vm, flic_m = s.equipage[1], j = 0,
                x = rx, y = ry, z = rz, cap = cap, flic = nil, secours = nil, avant = {}, voiture = nil,
                service = s, essais = d.essais }
            return true
        end
    end
    return false
end

local secours_a_pied: ((sec: Secours) -> boolean)? = nil -- défini plus bas (appels à la police)
local function demande_perdue(d: Demande, pourquoi: string)
    local nom = if d.service ~= nil then d.service.nom else "police unit"
    if d.essais < ESSAIS_SERVICE then
        table.insert(file_services, 1, { service = d.service, secours = d.secours, essais = d.essais + 1, attente = 1.5 })
        log(string.format("%s : nouvel essai (%s)", nom, pourquoi))
        return
    end
    local sec, f = d.secours, secours_a_pied
    if sec ~= nil and f ~= nil and f(sec) then
        return
    end
    log(string.format("%s : renoncé (%s)", nom, pourquoi))
    annoncer(string.format("No %s available right now.", nom))
end

local function abandon(c: Commande, pourquoi: string)
    log("voiture de patrouille abandonnée : " .. pourquoi)
    liberer_modeles(c)
    if c.flic ~= nil then
        troupe:release(c.flic)
    end
    if c.voiture ~= nil then
        rendre_vehicule(c.voiture)
    end
    if c.passager ~= nil then
        troupe:release(c.passager)
    end
    commande = nil
    if c.service ~= nil then
        demande_perdue({ service = c.service, essais = c.essais or 0, attente = 0 }, pourquoi)
    elseif c.secours ~= nil then
        demande_perdue({ secours = c.secours, essais = c.secours.essais, attente = 0 }, pourquoi)
    end
end

-- Pièces montées sur un véhicule ; nil si la lecture échoue.
local function pieces(v: string): { [number]: boolean }?
    local sortie = buffer.create(16)
    if not appel("VEHICLE::_GET_MOD_ITEMS_ON_VEHICLE", "h,buf->", v, sortie) then
        return nil
    end
    local adresse = buffer.readu32(sortie, 0) + buffer.readu32(sortie, 4) * 0x100000000
    if adresse == 0 then
        return nil
    end
    -- Nombre de pièces en +0x08 (relevé en jeu par Leonida Patrol) ou +0x10 (Kerosene) ; valeurs à partir de +0x28.
    local tete = vise.memory.read(adresse, 0x28)
    if tete == nil then
        return nil
    end
    local n = buffer.readu32(tete, 0x08)
    if n < 1 or n > 2000 then
        n = buffer.readu32(tete, 0x10)
    end
    if n < 1 or n > 2000 then
        return nil
    end
    local mem = vise.memory.read(adresse, 0x28 + n * 4)
    if mem == nil then
        return nil
    end
    local l: { [number]: boolean } = {}
    for i = 0, n - 1 do
        l[buffer.readu32(mem, 0x28 + i * 4)] = true
    end
    return l
end

-- Essaie les variantes une à une (0,4 s chacune, hors de vue) jusqu'à celle qui porte la pièce voulue, puis la retient.
local variante_sue: { [string]: number } = {}
local function habiller(c: Commande, s: Service, v: string, dt: number): boolean
    local l, piece = s.variantes, s.piece
    if l == nil or piece == nil or c.habille then
        return true
    end
    local i = c.variante or 0
    c.variante_t = (c.variante_t or 0) + dt
    if i > 0 then
        if (c.variante_t or 0) < 0.4 then
            return false
        end
        local p = pieces(v)
        if p == nil then
            log("service " .. s.nom .. " : pièces illisibles")
        end
        if p ~= nil and p[piece] then
            variante_sue[c.voiture_m] = l[i]
            log(string.format("service %s : variante %08X, bonne pièce montée", s.nom, l[i]))
            c.habille = true
            return true
        end
    end
    local suivante = i + 1
    local sue = variante_sue[c.voiture_m]
    if i == 0 and sue ~= nil then
        suivante = table.find(l, sue) or 1
    end
    if l[suivante] == nil then
        log("service " .. s.nom .. " : aucune variante ne porte la pièce voulue")
        c.habille = true
        appel("VEHICLE::_APPLY_VEHICLE_PRESET_BY_HASH", "h,u32->", v, l[1]) -- la première de la liste, à défaut
        return true
    end
    c.variante, c.variante_t, c.attente = suivante, 0, 0
    appel("VEHICLE::_APPLY_VEHICLE_PRESET_BY_HASH", "h,u32->", v, l[suivante])
    return false
end

-- Deuxième membre de l'équipage, assis à côté du conducteur. Sans lui au bout de 8 s, on part quand même.
local function equipage_complet(c: Commande, s: Service): boolean
    local m = s.equipage[2]
    if m == nil or c.passager_fini then
        return true
    end
    if not c.passager_demande then
        c.passager_demande, c.attente = true, 0
        troupe:spawn_async({
            model = m, x = c.x - math.cos(c.cap) * 3, y = c.y - math.sin(c.cap) * 3, z = c.z,
            heading = 0, snap_ground = true, mission_entity = true, behavior = "none",
        }, function(p: string?, err: string?)
            if p == nil then
                log("service : passager pas apparu (" .. tostring(err) .. ")")
                c.passager_fini = true
            elseif commande ~= c or c.passager_fini then
                troupe:release(p)
            else
                c.passager = p
            end
        end)
        return false
    end
    if c.passager ~= nil then
        appel("PED::SET_PED_INTO_VEHICLE", "h,h,i32->", c.passager, c.voiture :: string, 0)
        c.passager_fini = true
    elseif c.attente > 8 then
        c.passager_fini = true
    end
    return c.passager_fini == true
end

-- Point de route le plus proche de vous (ou vous-même, loin de toute route).
local function pres_de_vous(): (number?, number?, number?)
    local ped = joueur()
    if ped == nil then
        return nil, nil, nil
    end
    local px, py, pz = position(ped)
    if px == nil or py == nil or pz == nil then
        return nil, nil, nil
    end
    local rx, ry, rz = point_route(px, py, pz)
    if rx ~= nil and ry ~= nil and rz ~= nil then
        return rx, ry, rz
    end
    return px, py, pz
end

local STYLE_URGENCE = 0x104083
local function rouler(v: string, x: number, y: number, z: number, vitesse: number, urgence: boolean)
    appel("TASK::_TASK_VEHICLE_DRIVE_TO_COORD_2", "h,v3,f32,i32,i32,f32,f32->",
        v, x, y, z, vitesse, 0, if urgence then STYLE_URGENCE else STYLE_RONDE, 10.0, 8.0)
end

-- Vous avez bougé depuis l'appel : le véhicule change de destination (au plus toutes les 5 s).
local function suivre_joueur(k: Trajet, v: string, vitesse: number, urgence: boolean, dt: number)
    local depuis = (k.suivi or 0) + dt
    k.suivi = depuis
    if depuis < 5 then
        return
    end
    k.suivi = 0
    local x, y, z = pres_de_vous()
    if x ~= nil and y ~= nil and z ~= nil and (x - k.x) ^ 2 + (y - k.y) ^ 2 > 25 * 25 then
        k.x, k.y, k.z = x, y, z;
        (k :: any).mieux = nil
        rouler(v, x, y, z, vitesse, urgence)
    end
end

-- Bloqué trop loin : on relance ; si rien n'y fait, on le pose sur une route plus proche de vous, jamais sous vos yeux.
type Bloque = { x: number, y: number, z: number, mieux: number?, bloque: number?, deplace: number? }
local PRES = 45.0 -- m : bloqué à cette distance, il est considéré comme arrivé
local function route_cachee(px: number, py: number, pz: number, v: string): (number?, number?, number?, number?)
    local depart = math.random() * 2 * math.pi
    for i = 0, 11 do
        local a, r = depart + i * math.pi / 6, if i % 2 == 0 then 55 else 75
        local x, y, z, c = point_route(px + math.cos(a) * r, py + math.sin(a) * r, pz)
        if x ~= nil and y ~= nil and z ~= nil and c ~= nil and not visible(x, y, z) then
            local d = math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
            if d > 35 and d < 100 and math.abs(z - pz) < 15 then
                local pres = vehicules_pres(x, y, z)
                if pres ~= nil and (#pres == 0 or (#pres == 1 and pres[1] == v)) then
                    return x, y, z, c
                end
            end
        end
    end
    return nil, nil, nil, nil
end
local function debloquer(k: Bloque, v: string, d: number, vitesse: number, urgence: boolean, dt: number, nom: string)
    if d < (k.mieux or math.huge) - 3 then
        k.mieux, k.bloque = d, 0
    else
        k.bloque = (k.bloque or 0) + dt
    end
    if (k.bloque or 0) < 12 or d < PRES then
        return
    end
    k.bloque = 0
    local ped = joueur()
    local vx, vy, vz = position(v)
    if ped == nil or vx == nil or vy == nil or vz == nil then
        return
    end
    local px, py, pz = position(ped)
    if (k.deplace or 0) < 4 and px ~= nil and py ~= nil and pz ~= nil and not visible(vx, vy, vz) then
        local x, y, z, c = route_cachee(px, py, pz, v)
        if x ~= nil and y ~= nil and z ~= nil and c ~= nil and math.sqrt((x - k.x) ^ 2 + (y - k.y) ^ 2) < d - 15 then
            appel("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", v, x, y, z + 0.5, false, false, false, 0.0)
            appel("ENTITY::SET_ENTITY_HEADING", "h,f32->", v, c)
            appel("VEHICLE::SET_VEHICLE_ON_GROUND_PROPERLY", "h,b,i32,b->b", v, false, 0, false)
            k.deplace, k.mieux = (k.deplace or 0) + 1, nil
            log(string.format("%s : bloqué à %.0f m, replacé hors de vue à %.0f m de vous", nom, d, math.sqrt((x - px) ^ 2 + (y - py) ^ 2)))
        else
            log(string.format("%s : bloqué à %.0f m, relancé (pas de route cachée libre)", nom, d))
        end
    else
        log(string.format("%s : bloqué à %.0f m, relancé", nom, d))
    end
    rouler(v, k.x, k.y, k.z, vitesse, urgence)
end

local function partir(c: Commande, s: Service, chauffeur: string, v: string)
    local x, y, z = pres_de_vous()
    if x == nil or y == nil or z == nil then
        x, y, z = c.x, c.y, c.z
    end
    if s.sirene then
        appel("VEHICLE::SET_VEHICLE_SIREN", "h,b->", v, true)
    end
    rouler(v, x, y, z, s.vitesse, s.sirene)
    local equipe = { chauffeur }
    if c.passager ~= nil then
        table.insert(equipe, c.passager)
    end
    table.insert(courses, { service = s, voiture = v, equipe = equipe, x = x, y = y, z = z,
        etape = "route", attente = 0, immobile = 0, px = c.x, py = c.y,
        t = 0, vus = {} })
    annoncer(string.format("The %s is on its way.", s.nom))
    log(string.format("service %s : en route (%s, équipage de %d)", s.nom, c.voiture_m, #equipe))
end

-- Le véhicule repart au hasard des rues, puis le jeu le reprend.
local function finir_course(k: Course, pourquoi: string)
    if existe(k.voiture) then
        appel("VEHICLE::SET_VEHICLE_SIREN", "h,b->", k.voiture, false)
        appel("VEHICLE::SET_VEHICLE_HAS_MUTED_SIRENS", "h,b->", k.voiture, false)
        local c = conducteur(k.voiture)
        if c ~= nil and c == k.equipe[1] then
            appel("TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", c, k.voiture, VITESSE_RONDE, STYLE_RONDE, false)
        end
    end
    for _, p in k.equipe do
        troupe:release(p)
    end
    rendre_vehicule(k.voiture)
    log(string.format("service %s : reparti (%s)", k.service.nom, pourquoi))
end

-- Sur place ----------------------------------------------------------------------------------------
-- Ambulance (26/12, demandé) : aucun soin de notre part. S'il y a une victime, l'équipage descend et il est
-- rendu au jeu, qui a son propre comportement d'ambulanciers. Sinon il repart au bout de 10 s.
-- Pompiers : s'il y a un feu, l'équipage descend et reste jusqu'à ce qu'il soit éteint ; l'extinction est laissée au jeu.
local RAYON_SOINS = 60.0 -- m autour du point d'appel
local SEUIL_BLESSE = 0.75 -- santé restante sous laquelle un PNJ debout compte comme blessé
local OBSERVER = 90.0 -- s : relevé (lecture seule) de ce que le jeu fait faire à l'équipage
local RAYON_FEU = 40.0 -- m
local FEU_MAX = 90.0 -- s
local CAMION = "0x9F174535F0776A5B" -- firetruk2

local function vrai(nom: string, e: string): boolean
    local ok, r = appel(nom, "h->b", e)
    return ok and r == true
end
local function mort(p: string): boolean
    return not existe(p) or vrai("ENTITY::IS_ENTITY_DEAD", p)
end
-- Par terre, quelle qu'en soit la raison : le jeu ne dit pas toujours « assommé » (vu le 26/12 : à terre, santé 50/150).
local function a_terre(p: string): boolean
    return vrai("PED::IS_PED_RAGDOLL", p) or vrai("PED::_IS_PED_LYING_DOWN", p) or vrai("PED::_IN_DOWNED_MOTION_STATE", p)
        or vrai("PED::IS_PED_INCAPACITATED", p)
end
-- Assommé et au sol (même lecture que Rivals ; IS_PED_IN_WRITHE fige le jeu).
local function assomme(p: string): boolean
    return (vrai("PED::WAS_PED_KNOCKED_OUT", p) or vrai("PED::IS_PED_INCAPACITATED", p))
        and (vrai("PED::IS_PED_RAGDOLL", p) or vrai("PED::_IS_PED_LYING_DOWN", p) or vrai("PED::_IN_DOWNED_MOTION_STATE", p))
        and not vrai("TASK::IS_PED_GETTING_UP", p)
end
local function sante(p: string): (number, number)
    local ok, n = appel("ENTITY::GET_ENTITY_HEALTH", "h->i32", p)
    local ok2, m = appel("PED::GET_PED_MAX_HEALTH", "h->i32", p)
    if ok and ok2 and type(n) == "number" and type(m) == "number" and m > 0 then
        return n, m
    end
    return 1, 1
end

local function chercher_patient(k: Course, ped: string): string?
    local choix, mieux = nil, math.huge
    for _, p in autour(ped) do
        if p ~= ped and not k.vus[p] and table.find(k.equipe, p) == nil and existe(p)
            and vrai("PED::IS_PED_HUMAN", p) and not en_vehicule(p) then
            local x, y = position(p)
            if x ~= nil and y ~= nil and (x - k.x) ^ 2 + (y - k.y) ^ 2 < RAYON_SOINS ^ 2 then
                local n, m = sante(p)
                local ko = a_terre(p)
                if mort(p) or assomme(p) or n < m * SEUIL_BLESSE then
                    local d = distance(k.equipe[2] or k.equipe[1], p) - (if ko then 1000 else 0) -- ceux qui sont à terre d'abord
                    if d < mieux then
                        choix, mieux = p, d
                    end
                end
            end
        end
    end
    return choix
end

local function remonter(k: Course)
    for i, p in k.equipe do
        if not mort(p) and not en_vehicule(p) then
            appel("TASK::CLEAR_PED_TASKS", "h,b->", p, false)
            appel("TASK::TASK_ENTER_VEHICLE", "h,h,i32,i32,f32,i32->", p, k.voiture, 40000, i - 2, 2.0, 1)
        end
    end
    k.action, k.t = "remonte", 0
end
local function descendre(k: Course, p: string)
    if en_vehicule(p) then
        appel("TASK::TASK_LEAVE_VEHICLE", "h,h,i32,h,u64,i32->", p, k.voiture, 0, AUCUN, 0, 0)
    end
    k.dehors = true
end

local function en_pose(p: string): boolean
    for _, nom in { "TASK::IS_PED_ACTIVE_IN_SCENARIO", "PED::IS_PED_USING_ANY_SCENARIO" } do
        local ok, r = appel(nom, "h,b->b", p, false)
        if ok and r == true then
            return true
        end
    end
    return false
end
type Observation = { equipe: { string }, voiture: string, victime: string, t: number, pas: number }
local observations: { Observation } = {}
-- Rend la raison du départ s'il n'y a rien à faire, et true quand l'équipage appartient au jeu.
local function confier(k: Course, dt: number): (string?, boolean)
    k.t += dt
    if k.action == nil then
        local ped = joueur()
        local v = if ped ~= nil then chercher_patient(k, ped) else nil
        if v ~= nil then
            local n, m = sante(v)
            log(string.format("ambulance : victime (morte %s, à terre %s, santé %d/%d) à %.0f m, l'équipage descend", tostring(mort(v)),
                tostring(a_terre(v)), n, m, distance(k.equipe[1], v)))
            for _, p in k.equipe do
                appel("PED::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS", "h,b->", p, false) -- il réagit de lui-même
                descendre(k, p)
            end
            k.patient, k.action, k.t = v, "descend", 0
        elseif k.t > ATTENTE_SUR_PLACE then
            return "personne à secourir", false
        end
        return nil, false
    end
    local dehors = true
    for _, p in k.equipe do
        dehors = dehors and (not existe(p) or not en_vehicule(p))
    end
    if not dehors and k.t < 8 then
        return nil, false
    end
    for _, p in k.equipe do
        troupe:release(p)
    end
    rendre_vehicule(k.voiture)
    table.insert(observations, { equipe = k.equipe, voiture = k.voiture, victime = k.patient :: string, t = 0, pas = 0 })
    log("ambulance : équipage rendu au jeu")
    return nil, true
end
local function observer(dt: number)
    for i = #observations, 1, -1 do
        local o = observations[i]
        o.t += dt
        o.pas += dt
        if o.t > OBSERVER then
            table.remove(observations, i)
        elseif o.pas >= 5 then
            o.pas = 0
            local mots = {}
            for _, p in o.equipe do
                table.insert(mots, if existe(p) then string.format("à %.0f m de la victime, scénario %s, en véhicule %s",
                    if existe(o.victime) then distance(p, o.victime) else -1, tostring(en_pose(p)), tostring(en_vehicule(p))) else "disparue")
            end
            local n = if existe(o.victime) then sante(o.victime) else -1
            log(string.format("ambulance : %.0f s après, %s ; victime santé %d", o.t, table.concat(mots, " | "), n))
        end
    end
end

local function combattre_feu(k: Course, dt: number): string?
    k.t += dt
    if k.action == "remonte" then
        local tous = true
        for _, p in k.equipe do
            tous = tous and (mort(p) or en_vehicule(p))
        end
        return if tous then "feu éteint" elseif k.t > 40 then "équipage pas remonté à temps" else nil
    end
    local ok, n = appel("FIRE::GET_NUMBER_OF_FIRES_IN_RANGE", "v3,f32->i32", k.x, k.y, k.z, RAYON_FEU)
    local feux = if ok and type(n) == "number" then n else 0
    if k.action == nil then
        if feux > 0 then
            log(string.format("pompiers : %d feu(x) à moins de %.0f m, l'équipage descend", feux, RAYON_FEU))
            for _, p in k.equipe do
                descendre(k, p)
            end
            k.action, k.t = "feu", 0
        elseif k.t > ATTENTE_SUR_PLACE then
            return "pas de feu"
        end
    elseif feux > 0 and k.t <= FEU_MAX then
        -- Qui éteint ? On note les déplacements des nôtres et la présence d'un camion envoyé par le jeu.
        for _, p in k.equipe do
            if existe(p) and existe(k.voiture) then
                k.loin = math.max(k.loin or 0, distance(p, k.voiture))
            end
        end
        if not k.autre and k.equipe[1] ~= nil and existe(k.equipe[1]) then
            for _, v in vehicules_autour(k.equipe[1]) do
                if v ~= k.voiture and modele(v) == CAMION then
                    k.autre = true
                    log("pompiers : un autre camion, envoyé par le jeu, est aussi sur place")
                    break
                end
            end
        end
    else
        log(if feux == 0 then string.format("pompiers : feu éteint en %.0f s", k.t) else string.format("pompiers : encore %d feu(x) après %.0f s", feux, k.t))
        log(string.format("pompiers : les nôtres sont allés jusqu'à %.0f m du camion, autre camion %s", k.loin or 0, if k.autre then "oui" else "non"))
        remonter(k)
    end
    return nil
end

local function suivre_courses(dt: number)
    observer(dt)
    for i = #courses, 1, -1 do
        local k = courses[i]
        k.attente += dt
        local fini: string? = nil
        local x, y = nil, nil
        if existe(k.voiture) then
            x, y = position(k.voiture)
        end
        if x == nil or y == nil then
            fini = "véhicule disparu"
        elseif not k.dehors and conducteur(k.voiture) ~= k.equipe[1] then
            fini = "conducteur plus au volant"
        elseif k.etape == "route" then
            k.immobile = if (x - k.px) ^ 2 + (y - k.py) ^ 2 < 0.25 then k.immobile + dt else 0
            k.px, k.py = x, y
            suivre_joueur(k, k.voiture, k.service.vitesse, k.service.sirene, dt)
            local d = math.sqrt((x - k.x) ^ 2 + (y - k.y) ^ 2)
            debloquer(k :: any, k.voiture, d, k.service.vitesse, k.service.sirene, dt, "service " .. k.service.nom)
            if d < 14 or (d < PRES and (k.immobile > 4 or (k.bloque or 0) > 12)) then
                k.etape, k.attente = "place", 0
                appel("VEHICLE::SET_VEHICLE_HAS_MUTED_SIRENS", "h,b->", k.voiture, true) -- les feux restent
                log(string.format("service %s : sur place (à %.0f m du point)", k.service.nom, d))
            elseif k.attente > 240 then
                fini = string.format("pas arrivé, encore à %.0f m", d)
            end
        elseif k.service.role == "soins" then
            local au_jeu
            fini, au_jeu = confier(k, dt)
            if au_jeu then
                table.remove(courses, i)
                continue
            end
        elseif k.service.role == "feu" then
            fini = combattre_feu(k, dt)
        elseif k.attente > ATTENTE_SUR_PLACE then
            fini = "attente terminée"
        end
        if fini ~= nil then
            table.remove(courses, i)
            finir_course(k, fini)
        end
    end
end

-- Appel d'un service depuis urgences.luau. false si ce service est déjà en chemin ou sur place.
vise.exports.provide("patrouilles.service", function(cle: string): boolean
    local s = SERVICES[cle]
    if s == nil or joueur() == nil then
        return false
    end
    if commande ~= nil and commande.service == s then
        return false
    end
    for _, d in file_services do
        if d.service == s then
            return false
        end
    end
    for _, k in courses do
        if k.service == s then
            return false
        end
    end
    table.insert(file_services, { service = s, essais = 1, attente = 0 })
    log("service " .. s.nom .. " : appel reçu")
    return true
end)

-- Essai (menu de VISE) : le mécano debout face à vous, pour prendre sa photo. Rendu au jeu au bout d'une minute.
local modele_photo: string? = nil
local photo_t = 0.0
vise.exports.provide("patrouilles.portrait", function(): boolean
    local ped = joueur()
    if ped == nil or modele_photo ~= nil then
        return false
    end
    local x, y, z = position(ped)
    local ok, fx, fy = appel("ENTITY::GET_ENTITY_FORWARD_VECTOR", "h->v3", ped)
    if x == nil or y == nil or z == nil or not ok or type(fx) ~= "number" or type(fy) ~= "number" then
        return false
    end
    local _, cap = appel("ENTITY::GET_ENTITY_HEADING", "h->f32", ped)
    troupe:spawn_async({
        model = MECANO, x = x + fx * 2.5, y = y + fy * 2.5, z = z, snap_ground = true, mission_entity = true, behavior = "none",
        heading = ((if type(cap) == "number" then cap else 0) + 180) % 360,
    }, function(p: string?, err: string?)
        if p == nil then
            log("portrait : mécano pas apparu (" .. tostring(err) .. ")")
            return
        end
        modele_photo, photo_t = p, 60
        appel("TASK::TASK_TURN_PED_TO_FACE_ENTITY", "h,h,i32,f32,f32,f32->", p, ped, 60000, 0.0, 0.0, 0.0)
        log("portrait : mécano face à vous")
    end)
    return true
end)
-- Essais (menu de VISE) : un passant devant vous, en forme ou déjà assommé. Rendu au jeu au bout de deux minutes.
local PASSANTS = {
    "0x1DAA0FB76A94FC2C", -- a_m_x_aa_daywear_casual_mixed_mid_00
    "0x661A40406D56AD27", -- a_m_x_aa_camperrvpark_casual_mixed_mid_00
    "0xF42F8E7F9018E224", -- a_m_o_kl_genpop_casual_mixed_mid_00
    "0x2BCA866CE8670F3E", -- a_f_x_aa_daywear_casual_mixed_mid_00
}
local passants: { { p: string, t: number } } = {}
local DEVANT = 3.0 -- m
-- Le point au centre de votre écran, à hauteur de votre personnage : direction de la caméra, pas celle du corps.
local function devant(ped: string): (number?, number?, number?, number?)
    local x, y, z = position(ped)
    local ok, _, _, rz = appel("CAMERA::GET_GAMEPLAY_CAM_ROT", "i32->v3", 2)
    if x == nil or y == nil or z == nil or not ok or type(rz) ~= "number" then
        return nil, nil, nil, nil
    end
    if math.abs(rz) > 6.4 then
        rz = math.rad(rz)
    end
    return x - math.sin(rz) * DEVANT, y + math.cos(rz) * DEVANT, z, rz
end
local function passant(ko: boolean): boolean
    local ped = joueur()
    if ped == nil or #passants >= 5 then
        return false
    end
    local x, y, z = devant(ped)
    if x == nil or y == nil or z == nil then
        return false
    end
    troupe:spawn_async({
        model = PASSANTS[math.random(1, #PASSANTS)], x = x, y = y, z = z, heading = 0,
        snap_ground = true, mission_entity = true, behavior = "none",
    }, function(p: string?, err: string?)
        if p == nil then
            log("passant pas apparu (" .. tostring(err) .. ")")
            return
        end
        table.insert(passants, { p = p, t = 120 })
        -- Le jeu ne le crée pas exactement au point demandé, et vous avez pu tourner entre-temps : on le replace.
        local vous = joueur()
        if vous ~= nil then
            local nx, ny, nz, rz = devant(vous)
            local ax, ay = position(p)
            if nx ~= nil and ny ~= nil and nz ~= nil and rz ~= nil then
                appel("ENTITY::SET_ENTITY_COORDS_NO_OFFSET", "h,v3,b,b,b,f32->", p, nx, ny, nz, false, false, false, 0.0)
                appel("ENTITY::SET_ENTITY_HEADING", "h,f32->", p, (rz + math.pi) % (2 * math.pi)) -- tourné vers vous
                appel("ENTITY::PLACE_ENTITY_ON_GROUND_PROPERLY", "h,b->b", p, false)
                if ax ~= nil and ay ~= nil then
                    log(string.format("passant créé à %.1f m du point voulu, replacé (caméra %.2f)", math.sqrt((ax - nx) ^ 2 + (ay - ny) ^ 2), rz))
                end
            end
        end
        if ko then
            appel("TASK::TASK_KNOCKED_OUT", "h,i32,b->", p, 600000, false)
        else
            appel("TASK::TASK_STAND_STILL", "h,i32->", p, 60000)
        end
        log("passant d'essai apparu" .. (if ko then ", assommé" else ""))
    end)
    return true
end
vise.exports.provide("patrouilles.passant", function(): boolean
    return passant(false)
end)
vise.exports.provide("patrouilles.passant_ko", function(): boolean
    return passant(true)
end)

local function suivre_photo(dt: number)
    for i = #passants, 1, -1 do
        local q = passants[i]
        q.t -= dt
        if q.t <= 0 or not existe(q.p) then
            troupe:release(q.p)
            table.remove(passants, i)
        end
    end
    if modele_photo ~= nil then
        photo_t -= dt
        if photo_t <= 0 then
            troupe:release(modele_photo)
            modele_photo = nil
        end
    end
end

local function suivre_file(dt: number)
    local d = file_services[1]
    if d == nil then
        return
    end
    d.attente -= dt
    if d.attente > 0 or (commande ~= nil and (commande.secours ~= nil or commande.service ~= nil)) then
        return
    end
    local ped = joueur()
    if ped == nil then
        return
    end
    if commande ~= nil then
        abandon(commande, "remplacée par un appel")
    end
    table.remove(file_services, 1)
    local s, sec = d.service, d.secours
    local ok = false
    if s ~= nil then
        ok = commander_service(ped, d, s)
    elseif sec ~= nil then
        sec.essais = d.essais
        ok = commander_voiture(ped, sec)
    end
    if not ok then
        demande_perdue(d, "aucun point de route hors de vue")
    end
end

local function suivre_commande(dt: number)
    local c = commande
    if c == nil then
        return
    end
    c.attente += dt
    if c.etape == "charge" then
        local _, pret = appel("STREAMING::HAS_MODEL_LOADED", "u64->b", c.voiture_m)
        if pret == true then
            c.etape, c.attente = "cree", 0
        elseif c.attente > 10 then
            abandon(c, "modèle de voiture pas chargé")
        end
    elseif c.etape == "cree" then
        local avant: { [string]: boolean } = {}
        local l = vehicules_pres(c.x, c.y, c.z)
        if l == nil then
            abandon(c, "liste des véhicules illisible")
            return
        end
        for _, v in l do
            avant[v] = true
            local vx, vy = position(v)
            if vx ~= nil and vy ~= nil and (vx - c.x) ^ 2 + (vy - c.y) ^ 2 < (if c.service ~= nil then 64 else 20) then
                abandon(c, "place occupée")
                return
            end
        end
        local ok, pris = appel("VISE::_CREATE_VEHICLE", "u64,v3,f32->i32", c.voiture_m, c.x, c.y, c.z + 0.5, c.cap)
        if ok and pris == 0 and c.attente < 5 then
            return -- file du jeu occupée : on redemande
        end
        if not ok or pris ~= 1 then
            abandon(c, "création refusée (" .. tostring(pris) .. ")")
            return
        end
        c.avant, c.etape, c.attente = avant, "cherche", 0
    elseif c.etape == "cherche" then
        -- La voiture apparue à cet endroit depuis la demande.
        for _, v in vehicules_pres(c.x, c.y, c.z) or {} do
            if not c.avant[v] and modele(v) == c.voiture_m then
                appel("ENTITY::SET_ENTITY_AS_MISSION_ENTITY", "h,b,b->", v, true, true)
                c.voiture, c.etape, c.attente = v, "equipage", 0
                -- Le conducteur apparaît à 3 m de la portière.
                troupe:spawn_async({
                    model = c.flic_m, x = c.x + math.cos(c.cap) * 3, y = c.y + math.sin(c.cap) * 3, z = c.z,
                    heading = 0, snap_ground = true, mission_entity = true, behavior = "none",
                    loadout = if c.service == nil then NpcDirector.LOADOUTS.POLICE_OFFICER else nil,
                }, function(flic: string?, err: string?)
                    if commande ~= c then
                        if flic ~= nil then
                            troupe:release(flic)
                        end
                    elseif flic == nil then
                        abandon(c, "conducteur : " .. tostring(err))
                    else
                        c.flic = flic
                    end
                end)
                return
            end
        end
        if c.attente > 5 then
            abandon(c, "voiture créée introuvable")
        end
    elseif c.etape == "equipage" then
        local flic, v = c.flic, c.voiture :: string
        if not existe(v) then
            abandon(c, "voiture disparue")
        elseif flic == nil then
            if c.attente > 15 then
                abandon(c, "conducteur pas apparu")
            end
        elseif not existe(flic) then
            abandon(c, "conducteur disparu")
        else
            if not c.passager_demande and c.variante == nil then
                appel("PED::SET_PED_INTO_VEHICLE", "h,h,i32->", flic, v, -1)
            end
            local s = c.service
            if s ~= nil and not (equipage_complet(c, s) and habiller(c, s, v, dt)) then
                return -- le passager arrive
            end
            liberer_modeles(c)
            commande = nil
            if s ~= nil then
                partir(c, s, flic, v)
                return
            end
            local sec = c.secours
            if sec ~= nil then
                local pre = PREREGLAGES[c.voiture_m]
                if pre ~= nil then
                    local okp, err = appel("VEHICLE::_APPLY_VEHICLE_PRESET_BY_HASH", "h,u32->", v, pre)
                    log(string.format("911 : préréglage police %08X %s", pre, if okp then "posé" else "refusé : " .. tostring(err)))
                end
                annoncer("A police unit is on its way.")
                appel("VEHICLE::SET_VEHICLE_SIREN", "h,b->", v, true)
                local bx, by, bz = pres_de_vous()
                local but: Trajet = { x = bx or sec.x, y = by or sec.y, z = bz or sec.z }
                rouler(v, but.x, but.y, but.z, VITESSE_SECOURS, true)
                table.insert(interventions, { flic = flic, voiture = v, secours = sec, etape = "route", attente = 0, but = but })
                log(string.format("911 : voiture en route (%s, %d suspect(s))", c.voiture_m, #sec.suspects))
                return
            end
            appel("TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", flic, v, VITESSE_RONDE, STYLE_RONDE, false)
            table.insert(nos_voitures, { flic = flic, voiture = v })
            log(string.format("voiture de patrouille ajoutée (%s, juridiction 0x%08X)", c.voiture_m, c.j))
        end
    end
end

-- Appels au 911 ----------------------------------------------------------------------------------

local function vivant(p: string): boolean
    if not existe(p) then
        return false
    end
    local _, mort = appel("PED::IS_PED_DEAD_OR_DYING", "h,b->b", p, true)
    return mort ~= true
end

local function menotte(p: string): boolean
    local _, m = appel("TASK::IS_PED_CUFFED", "h->b", p)
    return m == true
end

-- Prochain suspect à interpeller : vivant, pas encore menotté, à moins de 120 m de l'appel.
local function prochain_suspect(it: Intervention): string?
    local s = it.secours
    for _, p in s.suspects do
        if vivant(p) and not menotte(p) then
            local x, y = position(p)
            if x ~= nil and y ~= nil and math.sqrt((x - s.x) ^ 2 + (y - s.y) ^ 2) < 120 then
                return p
            end
        end
    end
    return nil
end

local function fin_intervention(it: Intervention, pourquoi: string)
    if it.voiture ~= nil and existe(it.voiture) and conducteur(it.voiture) == it.flic then
        appel("TASK::TASK_VEHICLE_DRIVE_WANDER", "h,h,f32,u32,b->", it.flic, it.voiture, VITESSE_RONDE, STYLE_RONDE, false)
    end
    if nos_patrouilles[it.flic] == nil then
        troupe:release(it.flic)
    end
    if it.voiture ~= nil then
        appel("VEHICLE::SET_VEHICLE_SIREN", "h,b->", it.voiture, false)
        rendre_vehicule(it.voiture)
    end
    log("911 : intervention terminée (" .. pourquoi .. ")")
end

local function suivre_interventions(dt: number, ped: string)
    for i = #interventions, 1, -1 do
        local it = interventions[i]
        it.attente += dt
        local fini: string? = nil
        if not vivant(it.flic) then
            fini = "policier hors d'état"
        elseif it.etape == "route" then
            local fx, fy = position(it.flic)
            local but = it.but or (it.secours :: any) :: Trajet
            local d = math.huge
            if fx ~= nil and fy ~= nil then
                if it.voiture ~= nil and it.secours.cible == nil then
                    suivre_joueur(but, it.voiture, VITESSE_SECOURS, true, dt)
                end
                d = math.sqrt((fx - but.x) ^ 2 + (fy - but.y) ^ 2)
                local arrete = it.px ~= nil and it.py ~= nil and (fx - it.px) ^ 2 + (fy - it.py) ^ 2 < 0.25
                it.immobile = if arrete then (it.immobile or 0) + dt else 0
                it.px, it.py = fx, fy
                if it.voiture ~= nil then
                    debloquer(but :: any, it.voiture, d, VITESSE_SECOURS, true, dt, "911")
                end
            end
            if d < 25 or (d < 50 and (it.immobile or 0) > 4) then
                if it.voiture ~= nil and en_vehicule(it.flic) then
                    appel("TASK::TASK_LEAVE_VEHICLE", "h,h,i32,h,u64,i32->", it.flic, it.voiture, 0, AUCUN, 0, 0)
                end
                it.etape, it.attente = "descend", 0
                log("911 : voiture sur place")
            elseif it.attente > 240 then
                fini = string.format("arrivée trop longue, encore à %.0f m", d)
            end
        elseif it.etape == "descend" then
            if not en_vehicule(it.flic) or it.attente > 4 then
                it.etape, it.attente = "interpelle", 0
                it.suspect = nil
            end
        elseif it.etape == "interpelle" then
            local s = it.suspect
            if s == nil or not vivant(s) or menotte(s) or it.attente > 90 then
                if s ~= nil then
                    log("911 : suspect " .. (if menotte(s) then "menotté" elseif not vivant(s) then "hors d'état" else "pas interpellé à temps"))
                end
                local suivant = prochain_suspect(it)
                if suivant == nil then
                    if #it.secours.suspects == 0 then
                        -- Aucun suspect désigné : il vient voir l'appelant, puis repart.
                        local c = it.secours.cible
                        appel("TASK::TASK_GO_TO_ENTITY", "h,h,i32,f32,f32->", it.flic, if c ~= nil and existe(c) then c else ped, -1, if c ~= nil then 1.5 else 3.0, 2.0)
                        it.etape, it.attente = "enquete", 0
                    else
                        it.etape, it.attente = "fin", 0
                    end
                else
                    it.suspect, it.attente = suivant, 0
                    appel("TASK::TASK_ARREST_PED", "h,h->", it.flic, suivant)
                    log("911 : interpellation d'un suspect (tâche d'arrestation du jeu)")
                end
            end
        elseif it.etape == "enquete" then
            -- Il vient vous voir ; 10 s près de vous sans rien à faire, et il s'en va.
            local fx, fy = position(it.flic)
            local c = it.secours.cible
            local x, y = position(if c ~= nil and existe(c) then c else ped)
            if fx ~= nil and fy ~= nil and x ~= nil and y ~= nil and (fx - x) ^ 2 + (fy - y) ^ 2 < 36 then
                it.vu = (it.vu or 0) + dt
            end
            if (it.vu or 0) >= ATTENTE_SUR_PLACE or it.attente > 30 then
                fini = "rien à signaler"
            end
        elseif it.etape == "fin" then
            if it.attente > ATTENTE_SUR_PLACE then
                fini = "suspects traités"
            end
        elseif it.etape == "retour" then
            if it.voiture == nil or not existe(it.voiture) or conducteur(it.voiture) == it.flic then
                fini = "reparti"
            elseif it.attente > 40 then
                fini = "reparti à pied"
            end
        end
        -- Sa mission est finie : il remonte d'abord dans sa voiture.
        if (fini == "rien à signaler" or fini == "suspects traités") and it.voiture ~= nil and existe(it.voiture) then
            log("911 : " .. fini .. ", il retourne à sa voiture")
            appel("TASK::TASK_ENTER_VEHICLE", "h,h,i32,i32,f32,i32->", it.flic, it.voiture, 40000, -1, 2.0, 1)
            it.etape, it.attente = "retour", 0
            fini = nil
        end
        if fini ~= nil then
            fin_intervention(it, fini)
            table.remove(interventions, i)
        end
    end
end

-- Envoi depuis urgences.luau : x, y, z de l'appel et les suspects (poignées). true si quelqu'un vient.
vise.exports.provide("patrouilles.secours", function(x: number, y: number, z: number, suspects: { string }?, cible: string?): boolean
    local ped = joueur()
    if ped == nil then
        return false
    end
    local sec: Secours = { x = x, y = y, z = z, suspects = suspects or {}, essais = 1, cible = cible }
    local c = commande
    if c ~= nil and c.secours == nil and c.service == nil then
        abandon(c, "remplacée par un appel au 911")
    end
    if commande == nil and commander_voiture(ped, sec) then
        log("911 : appel reçu, voiture demandée")
        return true
    end
    log("911 : appel reçu, en attente d'une voiture")
    table.insert(file_services, { secours = sec, essais = 1, attente = 1.5 })
    return true
end)

-- Pas de voiture de cette juridiction (ou voiture ratée) : le policier du jeu le plus proche y va.
secours_a_pied = function(sec: Secours): boolean
    local ped = joueur()
    if ped == nil then
        return false
    end
    local meilleur: string? = nil
    local dmin = 250.0
    for _, p in autour(ped) do
        if est_policier(p) and vivant(p) and not est_a_nous(p) then
            local d = distance(ped, p)
            if d < dmin then
                meilleur, dmin = p, d
            end
        end
    end
    if meilleur ~= nil then
        troupe:track(meilleur, "911")
        table.insert(interventions, { flic = meilleur, voiture = nil, secours = sec, etape = "interpelle", attente = 0 })
        annoncer("A police officer is on the way.")
        log(string.format("911 : policier du jeu envoyé (%.0f m)", dmin))
        return true
    end
    -- Personne à proximité : un policier à pied arrive (modèle vu dans la juridiction, sinon celui du mod Police).
    local px, py, pz = position(ped)
    if px == nil or py == nil or pz == nil then
        log("911 : aucune unité disponible")
        return false
    end
    local j = juridiction_ici(px, py, pz)
    local m = (if j ~= nil then choisir_modele(j) else nil) or MODELE_SECOURS
    for _ = 1, 8 do
        local angle = math.random() * math.pi * 2
        local d = 50 + math.random() * 30
        local sx, sy, sz = point_trottoir(px + math.cos(angle) * d, py + math.sin(angle) * d, pz)
        if sx ~= nil and sy ~= nil and sz ~= nil and not visible(sx, sy, sz) then
            troupe:spawn_async({
                model = m, x = sx, y = sy, z = sz, heading = 0, snap_ground = true, mission_entity = true,
                behavior = "none", loadout = NpcDirector.LOADOUTS.POLICE_OFFICER,
            }, function(flic: string?, err: string?)
                if flic == nil then
                    log("911 : policier à pied pas apparu (" .. tostring(err) .. ")")
                    annoncer("No police unit available right now.")
                    return
                end
                table.insert(interventions, { flic = flic, voiture = nil, secours = sec, etape = "interpelle", attente = 0 })
                annoncer("A police officer is on the way.")
                log("911 : policier à pied envoyé")
            end)
            return true
        end
    end
    log("911 : aucune unité disponible")
    return false
end

local function nombre(): number
    local n = 0
    for _ in nos_patrouilles do
        n += 1
    end
    return n
end

-- Boucle ------------------------------------------------------------------------------------------
log(string.format("prêt : jusqu'à %d policier(s) à pied et %d voiture(s) en plus, modèles pris à la juridiction",
    MAX_A_PIED, MAX_EN_VOITURE))
local chrono = 0.0
local attente = 15.0
local attente_voiture = 25.0

local chrono_911 = 0.0
local chrono_courses = 0.0
vise.on_tick(function(dt: number)
    troupe:tick(dt)
    suivre_commande(dt)
    suivre_file(dt)
    suivre_photo(dt)
    chrono_courses += dt
    if chrono_courses >= 0.5 then
        suivre_courses(chrono_courses)
        chrono_courses = 0
    end
    chrono_911 += dt
    if #interventions == 0 then
        chrono_911 = 0 -- sinon la première intervention compterait tout le temps écoulé avant l'appel
    elseif chrono_911 >= 0.5 then
        local p = joueur()
        if p ~= nil then
            suivre_interventions(chrono_911, p)
        end
        chrono_911 = 0
    end
    chrono += dt
    attente -= dt
    attente_voiture -= dt
    if chrono < 2.0 then
        return
    end
    chrono = 0
    local ped = joueur()
    if ped == nil then
        return
    end
    noter_policiers(ped)

    -- Rendre au jeu celles qui ont disparu ou sont trop loin.
    for p in nos_patrouilles do
        if not existe(p) then
            nos_patrouilles[p] = nil
        elseif distance(ped, p) > DISTANCE_RENDUE then
            troupe:release(p)
            nos_patrouilles[p] = nil
            log("patrouille rendue au jeu (trop loin)")
        end
    end

    if attente <= 0 and not en_cours and nombre() < MAX_A_PIED then
        attente = ATTENTE_APPARITION
        ajouter(ped)
    end

    -- Voitures : rendues quand trop loin ou quand le policier n'est plus au volant.
    for i = #nos_voitures, 1, -1 do
        local r = nos_voitures[i]
        if not existe(r.flic) or not existe(r.voiture) or distance(ped, r.voiture) > VOITURE_RENDUE
            or conducteur(r.voiture) ~= r.flic then
            troupe:release(r.flic)
            rendre_vehicule(r.voiture)
            table.remove(nos_voitures, i)
            log("voiture de patrouille rendue au jeu")
        end
    end
    if attente_voiture <= 0 and commande == nil and #nos_voitures < MAX_EN_VOITURE then
        attente_voiture = ATTENTE_VOITURE
        commander_voiture(ped)
    end
end)

vise.on_unload(function()
    for _, it in interventions do
        if it.voiture ~= nil then
            rendre_vehicule(it.voiture)
        end
    end
    for _, r in nos_voitures do
        rendre_vehicule(r.voiture)
    end
    for _, k in courses do
        rendre_vehicule(k.voiture)
    end
    troupe:cleanup("release")
end)
