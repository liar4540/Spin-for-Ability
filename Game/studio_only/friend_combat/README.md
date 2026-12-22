# Friend's combat system and Sever (copy of what is in the Studio place)

M1, block, dash, ragdoll and **Sever** (called `WorldSlash` in the code). These scripts live in the Studio
place, not in Rojo: `default.project.json` doesn't include this folder, so editing a file here changes
nothing in the game, and an edit made in Studio has to be exported here again.

The folders match the places in Studio. `.server.luau` = Script, `.client.luau` = LocalScript,
`.luau` = ModuleScript. To restore one, paste it into the script of the same name.

- `ServerScriptService/WorldSlash` - Sever's hits and cooldowns; its numbers are in `ReplicatedStorage/Modules/Config`
- `ServerScriptService/CombatServer`, `Ragdoll` and `StarterCharacterScripts/CombatClient` - the combat Sever runs on
- `ServerStorage/SeverSounds.model.json` - the sounds and their settings
- Our side of the bridge is in Rojo: `src/server/Services/CombatBridge.luau`

Last exported: 2026-12-22.
