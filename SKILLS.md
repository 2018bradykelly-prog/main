# Development tools and checks

Read the working branch's README, rokit.toml, tools/check.sh and relevant source first. Record available tools per session. A historical tool list cannot establish current Studio access.

- Luau source lives under src. Rojo builds and syncs the place. Avoid hand-editing generated builds.
- On a compatible clean environment, run python3 tools/bootstrap.py if needed, then bash tools/check.sh. Inspect failures and capture the actual result.
- Use Lune for the branch's automated scenarios. Use Studio for physics, rendering, networking, input, animation, persistence and sound.
- For multiplayer, start a server with three clients. Exercise a chase, rescue, escape and round reset. Check the branch-specific acceptance list. Test solo bot behavior only on a build that includes it.
- Record the tested revision, device or viewport and any skipped checks. Keep asset uploads and publishing separate from local testing.
