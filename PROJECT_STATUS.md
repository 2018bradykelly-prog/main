# Escape the Chad · Shared project notes

Read this file on the escape-the-chad-prototype branch for the latest handoff across branches. Keep each build's evidence separate.

## Next session

Open the rebuilt ESCAPE_THE_CHAD.rbxlx on claude/funny-tesla-6np38b in Studio. Test solo results and one three-client chase, rescue, escape and reset. Check actual movement, prompt timing, UI and sound. ChaseSoundId remains empty. Record observations and next fix here.

## Branches reviewed on 2026-12-29

- **escape-the-chad-prototype** is the default. Its README describes a multiplayer prototype. Solo waits for another player. OG Chad captures on contact, survivors calibrate for BP, rescue each other and escape. The chase sound ID is documented as empty. The README reports automated checks. Live multiplayer remains unverified here.
- **claude/funny-tesla-6np38b** was three commits ahead before these notes. Its README describes solo practice with a bot, maps, voting, downed and carry states, abilities, procedural poses and persistent profiles. Verify these against that branch before treating them as working in Studio. Do not assume the default build contains them.

## Project index

- [Design and quality targets](DESIGN_VISION.md)
- [Development tools and checks](SKILLS.md)
- [Proposed priorities](ROADMAP.md)
- [Lessons and references](LEARNINGS.md)

## Handoff log

- 2026-12-29 · Compared the two branch histories and read both READMEs. Established shared notes. No gameplay changes or new playtest results.

- 2026-12-29 · claude/funny-tesla-6np38b at [546306e](https://github.com/2018bradykelly-prog/main/commit/546306eb064c2438020ba8f11503a4291bcd7091). Fixed the missing bot results row and expired cage, carry and recovery actions between ticks. Rebuilt and verified the place and ZIP. Rojo/Lune passed 48 scenarios (486 assertions), 15 source compilations, 48 place checks, 784 map checks and 68 HUD checks. A mock solo results check also passed. Studio runtime and multiplayer remain unverified. Next step is the Studio session above.
