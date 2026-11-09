# Reload

A tiny movable reload icon.

- **Left-click**: reload the UI.
- **Right-drag**: move the icon.
- Position is saved.

The click action is a secure macro button running `/reload`, so it does not call a protected function directly from addon Lua.

## Commands

```text
/reloadicon          show or hide
/reloadicon show
/reloadicon hide
/reloadicon reset    center the icon
/reloadicon lock
/reloadicon unlock
```

Alias: `/rlicon`

Moving or showing/hiding a secure button during combat is blocked by the client; the icon remains clickable for reloading.
