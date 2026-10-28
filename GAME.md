# Traffic Control Roguelike: Game Spec

## Core Loop
The player taps traffic lights at intersections to keep cars flowing. Each day is a round with three phases:
1. **Morning rush hour:** cars spawn at houses and drive out to the map edges.
2. **Normal traffic:** a steady mix of cars moves through the network.
3. **Evening rush hour:** the same cars return from outside the map to their houses.

A round ends when the day's traffic clears. Between rounds, the player can place upgrades.

## Fail Conditions
- A car waiting at a red light longer than **8 seconds** explodes. Each explosion costs one life.
- Traffic backing up past the map edge ends the round (Tetris-style pressure, to be tuned later).

## Upgrades (roguelike layer)
Upgrades are dropped onto intersections to make traffic easier. They are defined as data, not code.
- One-way road
- Roundabout
- Stop sign
- Interchange

Each upgrade has: `id`, `name`, `description`, `cost`, `effect`. Adding a new upgrade means adding an entry in `data/upgrades.json`.

## Map
- Day 1 starts with **one four-way intersection** (4 streets meeting).
- Each day, the map grows by adding streets and intersections at the edges.

## Architecture Rules
1. **Simulation is separate from rendering.** Roads, intersections, lights, and cars are plain data (GDScript classes or dictionaries) updated by a fixed-timestep tick. Nodes in the scene tree only *read* sim state to draw it.
2. **No game logic in scene nodes.** Scripts attached to visuals call the sim; they don't decide outcomes themselves.
3. **Data-driven content.** Upgrades, car types, and tuning values live in `data/*.json`, not hardcoded.
4. **Deterministic where possible.** Use a seeded RNG for spawns so bugs can be reproduced.
5. **Small, testable steps.** Each feature should be runnable with F5 and have a unit test for its logic when practical.

## Folder Layout
sim/ # pure logic: roads, intersections, lights, cars, tick loop
render/ # scenes and scripts that draw sim state
data/ # JSON: upgrades, tuning values
tests/ # unit tests for sim/
GAME.md


## Current Milestone
**Milestone 1:** One four-way intersection. One spawn point per arm. One tappable light per intersection. Cars spawn every 2 seconds, drive through at constant speed, and explode after 8 seconds at a red light. No upgrades, no day cycle yet.

## Out of Scope (for now)
- Steam/mobile export setup
- Art polish, sound, menus
- Day cycle and map expansion (come after Milestone 1 is fun)

## Working Notes for the AI Assistant
- Work on one task at a time and confirm it runs before moving on.
- Keep changes small. Don't refactor unrelated code.
- Ask before adding a new dependency or changing the folder layout.