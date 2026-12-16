FirestormWaittnbleed 1.53.0
============================
Target client: Firestorm WoW 12.0.7 (Interface 120007)

CONFIGURATION
-------------
1. Open /fw config and select MY BUFFS.
2. Leave the default important offensive/defensive spell list enabled, or disable
   it to show only your manually added spell IDs.
3. Enter a Spell ID and choose Add spell. Remove entries from the Custom spell IDs
   list when no longer needed.
4. Use /fw edit to show the empty bar preview and drag its DRAG TO MOVE handle.
   Use /fw edit again to lock the UI. /fw resetpos restores its default position.

PRESERVED
---------
- All four combo-point textures and existing Rogue normal/supercharged combo logic.
- Existing player, target, focus, group, partner and arena frames, castbars,
  nameplates, cooldown tracking, independent DR systems and shared custom DR icons.
- Existing SavedVariables names and existing saved settings. New settings are stored
  under FirestormWaittnbleed.ui.playerBuffBar and the existing positions table.
- The new bar reads only the player's helpful aura list; it does not modify existing
  aura, cooldown, DR, arena or nameplate tracking logic.

INSTALLATION
------------
1. Exit Firestorm completely.
2. Back up Interface\AddOns\FirestormWaittnbleed.
3. Replace it with the FirestormWaittnbleed folder from this ZIP.
4. Keep all four combo textures in the Media folder:
   ComboOrb.tga, ComboOrbGlow.tga, ComboSquare.tga, ComboSquareGlow.tga.
5. Start Firestorm normally. No SavedVariables reset is required.

VALIDATION / LIMITATIONS
------------------------
- Lua syntax parse and ZIP CRC/integrity check.
- Packaged Lua matches the standalone Lua file exactly.
- Existing Media assets are preserved byte-for-byte from 1.51.0.
- TOC target verified as Interface 120007 and version 1.52.0.
- No live in-game test was performed in this build environment. Verify that your
  chosen buff IDs are exposed in the player's HELPFUL aura snapshot in Firestorm
  12.0.7 and confirm their duration fields update as expected.
