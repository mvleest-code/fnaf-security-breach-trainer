# mvleest-code trainer for FNAF Security Breach

Load a game and press **Insert** to open or close the mouse-driven menu.
The trainer loads automatically through UE4SS when you start the game from Steam.

- **Player**: night vision (grainy phosphor green with glowing lights, a binocular mask or soft vignette, and the device readout: type, IR lamp, gain, clock, REC, heading, elevation, battery and targets in view) and a thermal view (low resolution and blurry, white hot, ironbow or rainbow colors, with a temperature scale and center reading) that shows animatronics and robots as glowing heat silhouettes along their skeleton, faint and blurry when they are behind a wall, up to 30 m (press N or K to cycle off, night, thermal; the HUD frames turn green, white or orange to match; both can use the binocular mask). Night vision has its own infrared beam that follows where you look. *Real night* (on by default, H toggles it) switches off every light in the world while night vision is on, including areas that load later and the lights of jumpscares, and darkens the camera feeds; your own flashlight and weapon light stay on. In the real night animatronics only see you when they come within 3 m (1-10 m), infinite stamina, debug cloaking, noclip flight, high jumps, walk speed, faster Gregory sprint, protection from normal damage, experimental jumpscare protection, low gravity and air control.
- **Equipment**: pick the Fazblaster, FazCam, flashlight or Fazwatch from the list. *Give item* adds it to your inventory, and *Refill* (or F8) tops it up. You can set Fazblaster ammo and FazCam flashes to an exact amount. Auto refill keeps the Fazwatch, Fazblaster, flashlight and flashes topped up. An optional crosshair marks where the Fazblaster hits (the screen center), only while you hold it. The battery HUD shows Freddy, Fazwatch and flashlight power as bars in the bottom-right corner, plus the Fazblaster ammo as one block per shot (for example 3/5). Aim assist turns the camera to the head of Chica, Roxy or Monty when one is close and in view while you hold the Fazblaster. Move the mouse yourself and it lets go for 2 seconds, so you can always look away and run. *Fazblaster rapid fire* keeps firing while you hold the left mouse button or right trigger (1-20 shots per second) and removes the wait between shots. *Fazblaster scope* zooms in (2-20x, change it with the scroll wheel or D-pad while aiming) with a sharp round scope and a red HUD-style reticle (glowing rings, crosshair and center circle) while you hold the right mouse button or left trigger with the Fazblaster, with a slower mouse for precise aiming. Press V, the middle mouse button or D-pad left/right while aiming to switch the scope between normal, night vision and thermal. *Fazblaster skin* swaps the Fazblaster for a fun 3D model that the trainer builds itself (smooth curved shapes, falling back to simple shapes if the game cannot draw them): a rubber chicken that squeezes and opens its beak when you fire, a toilet brush with a bristle head, a hissing black cat that swishes its tail, a heavy sniper rifle, a Brabant sausage roll with a cut end that shows the sausage, a black submachine gun that kicks back or a Glock-style pistol whose slide kicks back (press J to cycle, or pick one directly with 4 chicken, 5 toilet brush, 6 cat, 7 sniper, 8 sausage roll, 9 submachine gun, 0 pistol; the same key again brings back the normal Fazblaster; with size and position settings). Firing still works, without the laser beam and muzzle flash while a skin is shown. If the trainer's model pack is installed, the submachine gun is a detailed MP5 with a muzzle flash, real gunshot sounds, a spark where you hit, its own HUD icon and a bright weapon light under the barrel (L switches it on or off), the pistol is a detailed G17 Gen 5 with a working weapon light (also L) and the sniper is a detailed FN Ballista, both with a muzzle flash, gunshot sounds and a spark where you hit. *Brighter flashlight* raises the brightness (100-500%), the reach (100-300%) and optionally the beam width of the flashlight.
- **Freddy**: battery, infinite power, faster sprint, upgrades, calling Freddy, entering and exiting, and charging stations.
- **World**: a minimap in the top-left corner with the Fazwatch map and the animatronics around you (open the Fazwatch map once on each floor so the trainer learns which map belongs to which height), named saved locations, teleporting to loaded security cameras, nearby doors, the game clock, the story hour, slow motion, and a free camera (press F6 to return).
- **Cameras**: pin up to six security camera feeds to a HUD without opening the Fazwatch. Details are under [Security cameras](#security-cameras).
- **AI**: AI and world spawns, AI teleports, pausing or starting the AI manager, and freezing Chica, Roxy or Monty one at a time. You can select a loaded animatronic to stop its chase, move it or read the Vanny meter. A compass at the top of the screen, a distance HUD (two rows of four faces above the battery bars) and a lock-on target marker show where the animatronics are. On the compass, red dots are dangerous animatronics (large, with their face and distance) and endos or M.X.E.S. (small), white dots are S.T.A.F.F. bots (they can give you away) and the amber dot is Freddy. Harmless robots are left off. Known animatronics (Freddy, Roxy, Chica, Monty, Vanny, Moon, DJ Music Man and Mimic) also show their pixel face, both on the compass and in the distance HUD. The danger warning turns the screen edge red on the side of a nearby animatronic. When one is chasing you, the left and right edges both pulse like a heartbeat, strongest on its side.
- **Ruin**: M.X.E.S. and AR settings for spawn chance, spawn delay and scares, plus stopping the pseudo alert, pausing or resuming timers, and switching the V.A.N.N.I. mask with its status.
- **Collectibles**: a tracker that adds any collectible to your inventory.
- **Progress**: changes that can end up in your save:
  - security badge level and Party Passes;
  - separate buttons for the Party, Fazer Blast and Monty Golf Pass, when your game version has them as separate items;
  - the clock, single inventory items or all of them, and active missions;
  - a save backup that you have to confirm first.

  Use a test save for anything in this tab.
- **Profiles**: save and load sets of trainer options.

All selection lists are open, scrollable lists with a filter field; there are no pull-down menus.

Under World, *HUD opacity* makes the compass, minimap, distance HUD and battery bars more transparent (70% by default), so you can see the game behind them.

The HUD elements (compass, minimap, cameras, warnings and bars) wait until the game has finished loading: they stay hidden until you first move or look around after a load, because the game keeps you in place while its loading screen is shown.

Insert does nothing on the title and license screens, because you are not controlling a character there yet.

## Security cameras

The game only renders a camera while you look at it through the Fazwatch. The trainer captures the cameras itself, so you can watch them at any time.

- **HUD cameras**: up to six small camera windows, three at the top right and three at the bottom left.
  - **Auto:** turn on *Auto: show nearby Fazwatch cameras*. The HUD then shows the nearest cameras that the Fazwatch can show, and changes them as you walk around. *Number of automatic cameras* sets how many it shows.
  - **Manual:** tick the cameras you want and choose *Update HUD*. *Clear HUD cameras* removes them all.
- **Image settings**: the feeds show a clean image without the Fazwatch scanlines or flicker. You can change the brightness (4 is the same as the Fazwatch) and set the frames per second for each camera. More frames per second costs more performance.

Only cameras from your current world (the main game or the Ruin area) are listed.

The HUD cameras are smaller and slightly transparent by default (Camera size 70%, Camera opacity 75%). When an animatronic is in view of a camera, that window grows to full size, becomes fully visible (only for the animatronics: Chica, Roxy, Monty, Vanny, DJ Music Man, Sun/Moon, Headless Freddy and Mimic; ordinary robots are ignored), gets a red frame with the animatronic's name, and a message such as "ROXY ON CAMERA MAIN" appears below the compass for 3 seconds. The frame keeps blinking while the animatronic is in view: fast for the first 2 seconds, then slower. It blinks again only after the animatronic has been out of view for 5 seconds. You can turn this off under HUD cameras.

## Target marker

Under AI, *Show target marker* puts a hollow triangle on each animatronic you can see, with its name and distance below it. The markers also appear on their own while you look through the Fazblaster scope, night vision or thermal (thermal also marks animatronics behind walls within its range; the scope only marks what is inside its circle).

- When an animatronic comes into view it gets a large, blinking red triangle.
- The triangle then shrinks and stays on the animatronic in the color you chose.
- The red lock-on only plays again after the animatronic has been out of sight for 5 seconds.

You can change the triangle size, the length of the red blink and the color after lock-on.

## Collectibles

Open Collectibles, pick an item from the list (type to filter it) and choose *Give selected item*.

- The catalog comes from the inventory and message tables of your installed game.
- Each category shows how many you have and how many are missing.
- *Missing items only* filters the list. Items you already own are marked.

Added items can end up in your save.

## Saving locations

Stand where you want and open World. Type a name under Saved locations and choose *Save here*. Later, pick the name from the list and choose *Go to location*. Saving with the same name on the same map updates that location.

Locations are kept in `%LOCALAPPDATA%/fnaf9/Saved/mvleest-locations.txt`, so they survive a restart. The list shows the locations for the current map and campaign.

## Profiles

Open Profiles during a game session, type a name and choose *Save current options*. Saved profiles appear in a list: click one to switch to it right away. *Delete selected profile* removes the selected one. Profiles are stored in `%LOCALAPPDATA%/fnaf9/Saved` as `mvleest-profile-NAME.txt`, with the list of names in `mvleest-profiles.txt`.

Only toggles are saved. One-time actions, positions and text fields are left out. A profile only applies when you load it yourself.

## Installation

### With the installer (recommended)

1. Download `FnafSBTrainer-Setup-<version>.exe` from the latest [Release](https://github.com/mvleest-code/fnaf-security-breach-trainer/releases/latest).
2. Double-click it. If Windows SmartScreen warns you, choose *More info*, then *Run anyway*.
3. The installer finds the Steam folder (`Quarters`) itself. It then installs [UE4SS v4.0.0](https://github.com/UE4SS-RE/RE-UE4SS/releases/tag/v4.0.0), [ModMenu v1.4.0](https://github.com/mattdavida/ue4ss-ModMenu/releases/tag/v1.4.0), the trainer and its model pack (`FnafSBTrainer_P.pak` in `fnaf9/Content/Paks/~mods`).
4. Start the game from Steam, load a save and press **Insert**.

If you already used UE4SS for other mods, your UE4SS settings and `mods.txt` are kept. The uninstaller also leaves UE4SS in place.

To uninstall, go to Windows Settings > Apps > FNAF Security Breach Trainer.

### Manual

1. Extract `UE4SS_v4.0.0.zip` into `Quarters/fnaf9/Binaries/Win64`.
2. Extract `ModMenu.zip` into `ue4ss/Mods`, so that `ModMenu.lua` ends up in `ue4ss/Mods/shared/ModMenu`.
3. Extract `FnafSBTrainer-<version>-mod.zip` into `ue4ss/Mods`.
4. Optional: put `FnafSBTrainer_P.pak` (the model pack with the MP5, G17, FN Ballista, gunshot sounds and muzzle flash) in `Quarters/fnaf9/Content/Paks/~mods` (create the `~mods` folder if needed).

Tested with Steam build 11904663 (Unreal Engine 4.27).

To disable the trainer, rename `FnafSBTrainer/enabled.txt` while the game is closed. Trainer messages appear in `ue4ss/UE4SS.log` on lines that start with `[FnafSBTrainer]`.

## Development and releases

- **Checks:** `scripts/check-lua.ps1` checks the syntax and looks for accidental global variables and misspelled global names. Allowed global names are listed in `scripts/lua-globals.txt`.
- **Building:** `scripts/build.ps1` downloads UE4SS and ModMenu, then builds `dist/FnafSBTrainer-Setup-<version>.exe`. The versions and SHA256 hashes are in `deps.json`. Building needs [Inno Setup 6](https://jrsoftware.org/isinfo.php).
- **CI:** every push and pull request runs the checks and builds the installer in GitHub Actions.
- **Releases are automatic:** every push to `main` that passes the checks becomes a new GitHub Release with the installer.
  - `VERSION` holds `MAJOR.MINOR`, for example `1.0`. The workflow adds the last number itself (v1.0.1, v1.0.2, …).
  - For a bigger step, set `VERSION` to `1.1`.
  - To push without a release, put `[skip release]` in the commit message.

## License and disclaimer

The trainer is licensed under the [MIT license](LICENSE). UE4SS and ModMenu have their own MIT licenses; see `third_party/licenses`.

The model pack uses the "MP5 A2" model by Gintoki1234, the "G17 Gen 5 Handgun + Olight - NSW Police Force" model by 8sianDude and the "FN Ballista Sniper Rifle" model by Yevhen Avramenko (all [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)) and gunshot recordings from The Free Firearm Sound Library (CC0). Details are in `third_party/licenses/Model-pack-CREDITS.txt`.

This is a fan-made project. It is not made by or affiliated with Scott Cawthon, ScottGames or Steel Wool Studios. Use it at your own risk and back up your saves.

## Test status

- **Tested in game:** the trainer loads through Steam without Lua errors and shows the game session as active in a loaded main-game save. The security camera feeds, the HUD cameras and the target marker work in game.
- **Not tested in game yet:** the neon menu style, the centered menu and the automatic Fazwatch HUD.
- **Requirements and limits:**
  - Jumpscare protection acts when the local controller takes over a JumpscarePawn. Other scripted deaths can still happen.
  - The Ruin options need a loaded Ruin chapter. Switching the mask needs the mask to be collected first.

The reflected game functions are based on the [FNaFMenuLoader SDK](https://github.com/Skizzium/FNaFMenuLoader/tree/9e9f7676c71a890dfa5595da4b7a0145071fb466/Source/fnaf9/Public).
