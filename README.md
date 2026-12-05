# mvleest-code trainer voor FNAF Security Breach

Laad een spel en druk op **Insert** om het muisgestuurde menu te openen of te sluiten.
De trainer laadt automatisch via UE4SS wanneer je de game vanuit Steam start.

- **Speler** — stamina, debug-cloaking, vliegen zonder botsingen, hogere sprongen, loopsnelheid, Gregory-sprint, bescherming tegen gewone schade, experimentele jumpscarebescherming, zwaartekracht en luchtbesturing.
- **Uitrusting** — overzichtelijke keuzelijst met Fazblaster-lading, FazCam-flitsen, zaklamp en Fazwatch; selecteer een item en vul het aan. De Fazblaster- en FazCam-lading zijn ook handmatig instelbaar; F8 vult de gekozen uitrusting aan. Daarnaast automatisch bijvullen en oneindige Fazblaster-lading.
- **Freddy** — batterij, oneindige energie, sneller rennen, upgrades, oproepen, in- en uitstappen en laadstations.
- **Wereld** — opgeslagen locaties met naam, bestemmingen bij geladen beveiligingscamera's, nabije deuren, spelklok, verhaaluur, slow motion en vrije camera met F6 om terug te keren.
- **Camera's** — zoek geladen beveiligingscamera's en open hun feed. F7 sluit de feed.
- **AI** — AI- en wereldspawns, AI-teleportatie, AI-manager pauzeren/starten, Chica/Roxy/Monty afzonderlijk bevriezen, geladen AI selecteren, achtervolging onderbreken, verplaatsen en de Vanny-meter uitlezen.
- **Ruin** — M.X.E.S.- en AR-instellingen voor spawnkans, wachttijd en schrikmomenten, plus pseudo-alarm, timers pauzeren/hervatten en V.A.N.N.I.-maskerwissel met status.
- **Voortgang** — badge, Party Passes, aparte knoppen voor Party/Fazer Blast/Monty Golf Pass (als de gameversie ze als losse items aanbiedt), klok, losse of alle inventarisitems, actieve missies en een bevestigde savegame-back-up. Gebruik een testsave voor acties die in de save kunnen komen.

Insert blijft uitgeschakeld op de titel- en licentiepagina waar je nog geen speelbaar personage bestuurt. Een back-up van de oorspronkelijke vensterinstellingen staat in GameUserSettings.before-windowed.ini.
## Verzamelitems

Open Verzamelitems, zoek op naam of categorie en kies Gekozen item toevoegen. De catalogus gebruikt de inventaris- en berichtentabellen van je huidige game. Per categorie staat er hoeveel je hebt en hoeveel er ontbreken. Gebruik Alleen ontbrekende items om de lijst te filteren. Items die je al bezit zijn gemarkeerd. Toegevoegde items kunnen in je save terechtkomen.

## Locaties opslaan

Ga op de gewenste plek staan en open Wereld. Typ een naam bij Opgeslagen locaties en klik op Hier opslaan. Kies later de naam uit de lijst en druk op Ga naar locatie. Dezelfde naam op dezelfde kaart werkt die locatie bij.
Locaties blijven na een herstart beschikbaar in %LOCALAPPDATA%/fnaf9/Saved/mvleest-locations.txt. De lijst toont locaties voor de huidige kaart en campagne.

## Profielen

Open Profielen in een actieve speelsessie. Kies een naam en klik op Profiel opslaan.
Laad een profiel door dezelfde naam te typen en Profiel laden te kiezen. De profielen staan in %LOCALAPPDATA%/fnaf9/Saved als mvleest-profile-NAAM.txt.
Alleen tijdelijke schakelaars worden opgeslagen. Eenmalige acties, posities en invoervelden worden niet meegenomen. Profielen worden alleen toegepast als je ze zelf laadt.

## Installatie

### Met de installer (aanbevolen)

1. Download `FnafSBTrainer-Setup-<versie>.exe` bij de nieuwste [Release](https://github.com/mvleest-code/fnaf-security-breach-trainer/releases/latest).
2. Dubbelklik. Geeft Windows SmartScreen een waarschuwing: *Meer informatie* > *Toch uitvoeren*.
3. De installer vindt de Steam-map (`Quarters`) zelf en installeert [UE4SS v4.0.0](https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/v4.0.0), [ModMenu v1.4.0](https://github.com/mattdavida/ue4ss-ModMenu/releases/tag/v1.4.0) en de trainer.
4. Start de game via Steam, laad een save en druk op **Insert**.

Had je UE4SS al voor andere mods? Dan blijven je UE4SS-instellingen en `mods.txt` staan, en laat de uninstaller UE4SS bij verwijderen ook staan.
Verwijderen: Windows Instellingen > Apps > FNAF Security Breach Trainer.

### Handmatig

Pak `UE4SS_v4.0.0.zip` uit in `Quarters/fnaf9/Binaries/Win64`, pak `ModMenu.zip` uit in `ue4ss/Mods` (zodat `ModMenu.lua` in `ue4ss/Mods/shared/ModMenu` staat) en pak `FnafSBTrainer-<versie>-mod.zip` uit in `ue4ss/Mods`.

Getest met Steam-build 11904663 (Unreal Engine 4.27). De trainer uitschakelen kan door `FnafSBTrainer/enabled.txt` te hernoemen terwijl de game dicht is. Het bestand `ue4ss/UE4SS.log` bevat regels met `[FnafSBTrainer]`.

## Ontwikkelen en releasen

- `scripts/check-lua.ps1` controleert syntax, onbedoelde globale variabelen en tikfouten in globale namen (toegestane namen: `scripts/lua-globals.txt`).
- `scripts/build.ps1` downloadt UE4SS en ModMenu (versies en SHA256 in `deps.json`) en bouwt `dist/FnafSBTrainer-Setup-<versie>.exe`. Vereist [Inno Setup 6](https://jrsoftware.org/isinfo.php).
- Elke push en pull request draait de controles en bouwt de installer in GitHub Actions.
- **Releases gaan automatisch:** elke push naar `main` die door de controles komt, wordt een nieuwe GitHub Release met de installer. `VERSION` bevat `MAJOR.MINOR` (bv. `1.0`); het laatste cijfer telt de workflow zelf op (v1.0.1, v1.0.2, …). Zet `VERSION` op `1.1` voor een grotere stap. Geen release voor een push: zet `[skip release]` in het commitbericht.

## Licentie en disclaimer

De trainer valt onder de [MIT-licentie](LICENSE). UE4SS en ModMenu hebben hun eigen MIT-licenties (zie `third_party/licenses`).
Dit is een fan-made project en is niet gemaakt door of verbonden aan Scott Cawthon, ScottGames of Steel Wool Studios. Gebruik op eigen risico en maak een back-up van je saves.

## Teststatus

De bijgewerkte trainer is zonder Lua-startfout geladen via Steam. De titel en melding Speelsessie actief zijn gecontroleerd in een geladen basisgame-save. Het huidige menu gebruikt een donkerpaars thema met roze accenten en lila tekst en twee rijen tabbladen, gebaseerd op de sfeer van het Security Breach-menu en opent standaard rechts. De invoer op de licentiepagina blijft beschikbaar voor de game. De jumpscarebescherming grijpt aan wanneer de lokale controller een JumpscarePawn overneemt. Andere gescripte doodsroutes kunnen afzonderlijk werken. De Ruin-opties vereisen een geladen Ruin-hoofdstuk en voor het wisselen moet het masker al verkregen zijn.
De gereflecteerde functies zijn gebaseerd op de [FNaFMenuLoader SDK](https://github.com/Skizzium/FNaFMenuLoader/tree/9e9f7676c71a890dfa5595da4b7a0145071fb466/Source/fnaf9/Public).









