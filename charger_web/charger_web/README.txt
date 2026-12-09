CHARGER 70 F&F - STARFALLEX (NO ADDON)

FILES
  charger_body*.obj / charger_wheel*.obj car mesh in 4 detail levels (full/med/lite/mini);
                                         the script picks one per player from their triangle budget.
                                         Upload ALL of them.
  textures/*.png                         converted from the addon's .vtf files
  sounds/*.ogg                           engine sounds converted from the .wav files
  charger_70_fnf_web.lua                 the Starfall script

SETUP
1. Upload everything except the .lua (keep the textures/ and sounds/ folders) to a
   host Starfall allows. GitHub: new public repo -> upload the folder.
2. Open charger_70_fnf_web.lua and set BASE_URL to the folder's raw link, ending in "/":
     https://raw.githubusercontent.com/USER/REPO/main/charger_web/
   (charger_body.obj must be reachable at BASE_URL .. "charger_body.obj")
3. Paste the script into a Starfall chip and place it.
   Starfall may ask each player to accept permissions (URL mesh / material / sound).
4. Press E near the driver's seat.

IF SOMETHING LOOKS OFF (settings at the top of the script)
  Wheels spin backwards ........ SPIN_SIGN = -1
  Car looks inside-out ......... tell me; the OBJ triangle winding can be flipped
  Paint color .................. BODY_COLOR
  Handling ..................... MASS, ENGINE_FORCE, GRIP, STEER_*, SUSP_LEN
