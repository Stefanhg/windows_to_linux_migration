# Repository instructions

When asked to "integrate" a script, add it to the root installation workflow by updating `install_all.sh` to invoke it.

## README

Use `readme.md` as a quick overview. Give each script one row in the Scripts table with its name and a short description of what it does for the user. Name the specific problem and affected hardware or software when they matter. Use these examples:

> Makes .exe files run in Wine on double-click, shows .exe's embedded icon

> Adds workaround to IPv6 with Zyxel routers in case it does not work

Omit individual run commands, prerequisites, implementation details, and troubleshooting from the Scripts table. `install_all.sh` runs integrated scripts, and each script reports missing requirements itself.

## Scripts

When a script needs `sudo`, check that it is available before invoking it. If it is missing, print a clear error and exit with a nonzero status.
