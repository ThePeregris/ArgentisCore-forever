# ArgentisCore – WoW Forever Edition

**ArgentisCore** is the foundation library for the Argentis addon suite, developed for WoW Forever.<br>
*It provides shared functionality and infrastructure used by Argentis modules and addons.*
<a href="https://www.paypal.com/donate/?hosted_button_id=VLAFP6ZT8ATGU">
  <img src="https://github.com/ThePeregris/MainAssets/blob/main/Donate_PayPal.png" alt="Tips Appreciated!" align="right" width="120" height="75">
</a>
<br><br><br>
<hr>

## Features

- Global combat foundation (auto-attack state tracking, health/power percentage helpers)
- Aura helpers (buffs, debuffs, stacks, dispel types) built on `C_UnitAuras`
- Spell helpers (known/ready checks) built on `C_Spell` and `C_SpellBook`
- Shared addon framework (tabbed panels, toggles, sliders, cycle buttons, persistent alerts)
- Central `/ag <module>` dispatcher so modules do not overwrite each other's slash commands
- Centralized configuration and saved variables (`ArgentisCoreDB`)

## Compatibility

- Game: WoW Forever
- Client: WoW Forever (Mainline-family UI, Lua 5.1)
- TOC interface: `16001`
- Addon folder: `ArgentisCore`

> This version is **not** compatible with the Vanilla 1.12 client. Versions up to 1.12 targeted
> Vanilla (Lua 5.0); 1.13-forever is a port to the Forever client API.
>
> Checked against Blizzard's UI source for the Forever client (build 1.60.1.71427). If the game
> flags the addon as out of date, enable "Load out of date AddOns" in the AddOns menu.

## Installation

1. Download the latest release.
2. Extract the `ArgentisCore` folder.
3. Place it inside your WoW Forever installation:

   `Interface/AddOns/`

4. Launch the game.

## Commands

| Command | Description |
| --- | --- |
| `/agcore` | Opens the Argentis Core panel (debug toggle, list of installed Argentis modules) |
| `/ag <module>` | Opens the panel of a registered module (lists modules if none matches) |
| `/agattack` | **Deprecated.** Use the native `/startattack` in your macros instead |

## Notes for module authors

Changes from 1.12 that affect modules built on the Core:

- **Auras are matched by name.** `Core.HasBuff(unit, auraName)`, `Core.HasDebuff(unit, auraName)` and
  `Core.GetDebuffStacks(unit, auraName)` no longer take a texture fragment, because aura icons are
  now numeric file IDs.
- **Secret values.** In restricted combat contexts the client may hide aura, health and cooldown data.
  The Core returns `nil` ("unknown") instead of raising an error. `Core.GetHealthPct` and
  `Core.GetManaPct` can return `nil`; handle it.
- **Spell and action helpers.** `Core.FindSpellId` returns the spell ID of a *known* spell.
  `Core.Ready` uses `C_Spell.GetSpellCooldown` (a table) and `C_Spell.IsSpellUsable`.
  `Core.GetActionName` only returns names for spell slots, not macros or items.
- **Auto-attack.** `StartAttack` and `AttackTarget` are protected functions and cannot be called by
  addons. `Core.StartAttack` is kept only for compatibility and does nothing. Use `/startattack`.
  `Core.IsAttacking` is still tracked through `PLAYER_ENTER_COMBAT` / `PLAYER_LEAVE_COMBAT`.
- **Script handlers.** Use `function(self, event, ...)`. The old `this`, `event` and `arg1` globals
  do not exist.
- **Panels.** Frames that use `SetBackdrop` must be created with the `BackdropTemplate` template.
  The slider helper uses `OptionsSliderTemplate`, which lives in Blizzard's deprecated templates.

## Version

Current version: 1.13-forever

## License

This project is licensed under the MIT License.
