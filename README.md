# Dead Ends

A co-op zombie shooter for one to four players, with a city generated fresh
for every game. Made in Godot 4.8 (typed GDScript). Early and unfinished:
grey boxes and stand-in models. This file is how to run what is here.

## Run it

### Quick start

    ./play.sh                      # update, prepare Godot's files if needed, play

`play.sh` pulls the latest game (never discarding local changes; offline it just
carries on), rebuilds Godot's import cache when a new `class_name` has arrived
(without that the game opens a blank grey window), and starts the game. It needs
Godot 4.8 or newer on `PATH`. The two-PC test: host on one PC, join and follow
on the other:

    ./play.sh -H                   # PC one
    ./play.sh -j ADDRESS -f        # PC two (the bot follows you)

`./play.sh --help` lists the rest (`-s` solo, `-p` port, `-S` seed, `-d`
difficulty, `-c` check only, `--` passes arguments straight to the game). Its
log is in `~/.local/state/dead-ends/play.log`. `play.sh` always names a
difficulty level: `normal` unless `-d` gives another (see *Difficulty*).

### Running godot directly

If you start godot yourself, run `godot --headless --path . --import` after a
pull that adds a file with `class_name`, or the game opens a blank window.

    godot --path ~/Projects/deadends          # play (opens the menu)
    godot --path ~/Projects/deadends -e       # open the editor

Controls: W A S D move, mouse looks, left button fires (or swings the
machete), right button aims (a gun with a scope), R reloads, 1 takes the
secondary weapon in hand and 2 the primary, the mouse wheel changes between
them, F shoves with a gun in hand, Space jumps,
Shift sprints, E (the use action) opens and closes a safe room's door (held
beside a downed teammate, it helps him up instead: see *Going down* below;
held with a med kit, it heals; held beside a pickup, it takes it: see *Med kits and ammunition piles*), Esc frees
the mouse pointer (click to take it back). When nobody is left standing (everyone dead
or down), Enter on the host's machine starts a new round. The pistol carries
12 rounds; its spare rounds never run out on easy, normal and hard, and on
expert and legendary they are counted like every other gun's (the numbers are
the level's: see *Difficulty*). Every gun is full again at every restarted
round; a new section gives back what the level's restock says (all of it up
to hard), and an ammunition pile lying in the street tops the spare rounds up
(see *Med kits and ammunition piles*). The host keeps the true count of every
player's rounds: a client's own screen counts at once, and if the host's
count ever differs (a shot it refused, a reload cut short) the number shown
changes to the host's; a shot the host counts as having no round does no
damage. The start menu's Options page remaps every
key and mouse button above (the wheel too); it is reachable only from the start
menu, covers keyboard and mouse only (there is no gamepad support), and saves
each change at once in the per-user settings file, not in the project folder.

### Going down

A player whose health reaches zero goes **down** instead of dying. Down, he
cannot move, jump, shove, change weapon or open a door, but can look around,
and the view drops to the ground. If he carries the pistol it comes out (a
reload or a scope on the gun in hand is dropped) and fires half as often as
standing, with its normal reload; a player who carries the machete instead
cannot attack while down. He **bleeds out** in 45 s, and every zombie hit
takes 5 s off that; when it runs out he is dead, as before. Zombies still go
for a downed player, but count him 3 m further away than he is, so a standing
player about as near is chased first. A standing teammate within 2 m who
**holds the use action** (E) for 4 s without a break helps him up: he stands
where he lay with 30 health and the weapon he had in hand before. Letting go,
moving out of reach, going down or dying (either of them) stops it, and the
next hold starts from zero; being hit does not. One helper per downed player,
one downed player per helper; with two downed in reach, the use action means
the nearest that nobody else is helping. While helping, a player can look, walk, reload
and change weapon, but not fire or shove (a machete swing already under way
when he goes down or starts helping lands nothing). Beside both a downed teammate and a
safe room's door, the use action helps the teammate. The screen of a downed
player says DOWN with the seconds left; everyone else sees him lying on the
ground under a "DOWN 32 s" label that turns red under 10 s, and is offered
"Hold E  help NAME up" in reach, with a bar while helping. A player can go down
any number of times. A med kit does not help a downed player up: the revive
does, and costs nothing. When nobody is left standing the run has failed: every
downed player dies at once and the screen is the usual everyone-dead one, so
alone with no bots going down ends the run. A restarted round, a new section
and a beaten wave stand the downed up at full health, as they bring back the
dead. A downed player counts as living for the safe room: one lying outside
holds the section's end back, since he can still be saved. Bots go down too,
fire their pistol from the ground at the nearest zombie they can see, go to a
downed teammate within 60 m that nobody else is helping and help him up
(opening a safe room's shut door that stands between them), and
never make for the safe room while a teammate is down. The host decides all of
it. The numbers above are normal's; every one of them is the difficulty
level's (bleed-out 60 s on easy, 20 s on legendary, and so on), kept in its
file under `data/difficulty/` and read through `scripts/down_rules.gd`.

### A run and its sections

A game is a **run** of **sections**, 5 by default. Each section is one city
map: get from the start square to the **safe room**, a room behind a red door
in the north edge wall at the finish square (the green pillar of light stands
over it). A section is complete when every LIVING player is inside the room
and its door is closed (at least one must be alive; a downed player counts as
living, the dead are not waited for, and a player who has left is not counted). The door starts closed. Any standing player within 3 m
of it opens or closes it with E, from either side and facing any way;
an open door lets zombies in, a closed one stops players and zombies, and it
will not close while someone stands in the doorway itself (the screen says
so). The door has a barred window: zombies pile up against a closed door
and cannot hit anyone through it, and players can shoot them through the
bars. When the section is complete the zombies are cleared and the next
section loads everywhere at once, with no message and no wait but the
loading: a new city, and every player, the dead included, back alive with
full health in its **start room**, each gun given back the level's restock
(full on easy, normal and hard; three quarters of what it is missing on
expert, half on legendary, the magazine first). Every section after the first begins in one: the same
room turned round, beyond the south edge wall at the start square, with its
door closed, so to the players it is the room they just shut themselves
into. They open that door with E and walk out into the new map. Each room
also shows a second, darker door on its back wall that never opens: in the
room that ends a section it stands for the way on, in the room that begins
one for the way they came in. Barricades, zombies, kills and waves start afresh in each section.
The rooms hold nothing to pick up, but on the levels that say so (all
five, as a first guess) entering the next section gives every player and
bot who carries no med kit one. Everyone
dying in a section restarts that same section on the host's Enter, as
before: same map, everyone back at its start, every door closed. Completing the last section ends the run: everyone
sees "Run complete", and Enter on the host's machine starts a new run.

Section 1 of a run is the map `--seed` names; each later section's seed is
worked out from the run's first seed and the section number
(`Sections.section_seed` in `scripts/sections.gd`), so `--seed=N` gives the
same run, section after section, on every machine. The old test room
(`--level=room`) has no finish and no sections.

### Med kits and ammunition piles

Two things lie in the street, each a stand-in built of plain boxes with no
words on it (a med kit: white with a red cross; an ammunition pile: a heap
of olive boxes). Walking over one does nothing: a player takes one by
**holding the use action (E) for 2 s** while standing within 1.5 m of it and
facing it roughly (within 60 degrees either side of where he looks; no aim
is needed). Letting go, walking out of reach, turning away or going down
stops it, takes nothing, and the next hold starts from zero. The host times
the hold and decides it, from its own copy of where each player is and how
he faces; the screen says "Hold E: med kit" (or "Hold E: ammunition") while
one may be taken, shows "Taking the med kit" with the revive's bar during
the hold, and says why not when it may not be: "Med kit: Carrying one",
"Ammunition: Already used", "Ammunition: Nothing to gain".

Within 4 m of the player your screen shows, a pickup glows: warm and bright
when he may take it, a faint cold grey when he may not (carrying a kit, his
use of that pile spent, nothing to gain, down). It is a look on your own
screen only; others see their own.

- A **med kit** is a single item: a player carries at most one, takes it,
  and it is gone on every machine. When two hold on one, the first keeps it.
  Bots take kits too, the same way (they hold the use action beside it, and
  never while a living zombie is within 8 m of them).
- An **ammunition pile** (one kind for every gun) stays where it lies. Each
  use gives each gun the player carries half of that gun's starting spare
  rounds on the level, never more than the starting number. Each **place in
  the game** (Anthony, Jeff, Lynette, Jessica) may use a given pile once
  (`pile_uses_per_player` in the level's file; 0 means no limit), counted by
  place, so taking over a bot's place, or leaving and rejoining, gives no
  second use; a bot's place counts like anyone's. A use that would give
  nothing (every counted gun full, or only an endless one) is refused and
  does not spend it. Bots never use one: their spare rounds never run out.
  The uses are forgotten when a round restarts and with each new section's
  piles.

The host lays them when a section starts, from the section's seed (the same
seed lays the same ones), on the route's streets after the start square,
spread along it: the route is cut into as many equal stretches as there are
pickups and one lies on each stretch, never nearer than 4 m to the side of
its street square (clear of buildings, rubble, barricades and the safe
room's door). How many comes from the level: kits 3 / 2 / 2 / 1 / 1 and
piles 4 / 3 / 3 / 3 / 2 from easy to legendary. A restarted round puts them
all back, a new section lays new ones, and a player who joins late finds
the ones still lying and knows which piles his place has used. The old test
room has none unless the host is started with `--room-pickups` (a kit and a
pile in front of the start, for tests and for looking).

Each player and bot starts a run (and a restarted round) with one med kit on
easy, normal and hard and none on expert and legendary; a player who takes a
bot's place carries the bot's kit, and a bot taking a leaver's place the
leaver's. The HUD shows "Med kit" above the health line while one is carried.

**Using a kit**: hold the use action (E) for 3 s. What a hold of the use
action does, highest first:

1. a downed teammate within reach: help him up (the revive, free);
2. a pickup within reach that you face and may take: take it;
3. a safe room's door within reach: a press opens or closes it;
4. a med kit, on the nearest standing teammate within 2 m who is hurt and
   whom you face (within 45 degrees of where you look, judged by the host);
5. a med kit on yourself, when you are hurt.

(The door stays above the kit: otherwise a hurt player carrying a kit could
never work a door, his own heal claiming every press.)

The screen offers "Hold E to heal Jeff" or "Hold E to heal yourself" only
when the hold would do that; while held it says "Healing Jeff" or "Healing
yourself" with the revive's bar from the first moment, and the healed
teammate sees "Anthony is healing you". At the end the healed one gets 60
health (never above full) and the kit is spent. Nothing is spent before
that: letting go, moving out of reach, turning away from the teammate,
going down or dying (either of you), the teammate getting up to full health
some other way, or a downed teammate or a door coming into reach (the use
action then means that) stops it, spends nothing and heals nothing, and the
next hold starts from zero; so does the section completing or the run
ending, and no hold starts after that. While healing you can look and walk (keep in
reach), not fire or shove. The host times every hold and decides who is
healed and when a kit is spent; a modified client asking it to heal without
a kit the host knows of, from across the map, or many times at once gets
nothing. Bots carrying a kit heal a standing teammate below 40 health within
20 m, and heal themselves below half health with no zombie within 8 m; a bot
carrying none goes to a kit within 10 m of it when no teammate who has none
is nearer to it, and holds the use action beside it to take it. A bot holds the use action for a kit only while it means
the heal the bot wants (it follows the same order as everyone): to heal
itself it first turns away from a hurt teammate in front of it, and going to
heal a teammate it walks on up to him while another hurt one is nearer in
front of it.

Signals for the art side: `Pickups.picked_up` (what, by whom, where; for a
pile, each use), `Pickups.highlight_changed` (a pickup's glow on this
screen), `HelpActs.heal_completed`, and the help act's `help_progress` for
the hold (a pickup's hold too, its target empty).

### Difficulty

Five levels: **easy**, **normal**, **hard**, **expert** and **legendary**,
chosen by the host when the game starts, with `-d NAME` in `play.sh`
(`./play.sh -s -d hard`) or `--difficulty=NAME` on the game's command line;
not on the menu. `play.sh` plays `normal` when none is named. Every joiner,
a late one too, plays the host's level whatever it was started with, and the
level stays the same for the whole game (a restart, a new section and a new
run keep it). An unknown name is refused, by `play.sh` and by the game, with
the list of names; so is `--difficulty=` with no name after it (only no
`--difficulty` at all plays the baseline). The level is shown small under the section line at the top
of the screen ("Difficulty: Hard").

Each level is one file in `data/difficulty/` (the numbers in
`scripts/difficulty_data.gd`, the list of levels in `scripts/difficulties.gd`):
zombie health and the damage of their blow (scales on the zombie's own
numbers), the waves (size of the first, growth, extra share per extra player,
seconds between zombies, seconds of rest), each gun's starting spare rounds (a
scale on its data file's number, which is never changed), whether the
pistol's spare rounds are endless (easy, normal and hard only), the safe
room's restock, every number of going down, and the med kits and
ammunition piles (kits carried at the start, the safe room's kit, how many
of each lie in a section, a kit's heal and its hold, a pile's share; the
2 s hold that takes a pickup and the one use of a pile per place are the
same on every level and the baseline). Normal is the game as it was
before levels existed except for the pistol's endless spare rounds; easy is
gentler and hard, expert and legendary steeper in every number, a test checks
the direction of each, and every file must set every number. All of them are
first guesses, to be settled by playing. Bots' spare rounds never run out on
any level.

A game started **without** `--difficulty` (a bare `godot` command, every
network test and the headless suite) plays the **baseline**,
`data/difficulty/baseline.tres`: the game exactly as it was before levels
existed, number for number, the pistol's spare rounds counted. It is not a
level and cannot be chosen by name; a test pins its numbers. On the baseline
nobody carries a med kit, no pickup is laid and the safe room gives none, so
the use action is the door and the revive, exactly as before.

## Play together

The menu's first two boxes say how many **survivors** the game has (1 to 4)
and who you are: Anthony, Jeff, Lynette or Jessica (placeholder names). Both
apply to **Play alone** and **Host a game**. Every place no person plays is
played by a **bot**, which follows the nearest person, shoots zombies and
barricades, goes into the safe room and closes its door once everyone is
in; a bot's spare rounds never run out. A person who takes a bot's place
keeps the bot's magazines for each weapon of the same kind, with the data
file's spare rounds. The names are shown over the other
players' heads. The menu remembers the name you last played and offers it
first next time, in its own list and among the names a host offers.

One player presses **Host a game**. The others type that machine's address
into the address box and press **Join a game**, and are then asked who to
play, from the names no person is playing. A joiner **takes that bot over**:
it appears where the bot stood, facing the same way, with the bot's health
(dead, if the bot was dead; down, with the bot's bleed-out left, if it was
down). When a player leaves, a bot takes the place
back the same way. With every place played by a person, a further joiner is
told the game is full; so a game of 1 survivor cannot be joined. The host's
machine must accept UDP on port 24565 (the port box) from the others.
The menu remembers the last address and port it joined successfully, and
offers them again next time; that note is kept in the player's own settings
folder on this PC (Godot's `user://settings.cfg`), not in the project.

To try it alone on one PC, start the game twice: host in one window, join
`127.0.0.1` in the other. The same from a shell, skipping the menu:

    godot --path . -- --host --players=4 --name=Jeff
    godot --path . -- --join=127.0.0.1 --name=Lynette

Every player carries two weapons: a primary (the assault rifle, the shotgun
or the sniper rifle) and a secondary (the pistol or the machete), each with
its own rounds. With nothing asked for that is the assault rifle, in hand,
and the pistol. `--primary=shotgun` or `--primary=sniper` and
`--secondary=machete` choose what is carried, and `--weapon=NAME` (any of
the five) which one is in hand at the start; they are launch arguments
only, each player gives their own, and they work with `--solo`, `--host`,
`--join` and with the menu (`./play.sh` takes `--primary`, `--secondary`
and `-w`). Changing weapon drops a reload under way, and the weapon taken
out cannot fire for 0.4 s. Shotgun: a pump gun, 8 pellets of 13, 6 shells and 36 spare, one shot per
0.9 s, 30 m, loaded one shell at a time (the reload can be broken off by
firing). Assault rifle: 26 a round, automatic at ten a second, 30 rounds and
150 spare. Sniper rifle: 150 a round (one kills a zombie), no spread, 300 m,
one shot per 1.2 s, 5 rounds and 30 spare; hold the right mouse button to
look through its 4x scope (the view narrows, turns four times slower, and a
stand-in scope picture is drawn). It has its own bolt-action model: the bolt
is worked after every shot (the spent .308 case is thrown), and a reload
opens the bolt and puts the rounds in one at a time through the top of the
action. Machete: no rounds; a swing every 0.55 s takes 60 from each of the
nearest three zombies within 2.4 m in front (two swings kill one), with
nothing solid between; it does not cut barricades. Bots carry the assault
rifle, in hand, and the pistol.

The shove (F, with a gun in hand, not the machete): every zombie within
2.2 m in front is pushed 3 m back and neither walks nor hits for 0.9 s; no
damage; one shove per 0.9 s, and the gun cannot fire for 0.35 s after it.
The host decides what moves. Bots shove a zombie that gets that close. All
these numbers are first guesses. The machete has its own swing (a
fast diagonal slash, a backhand next, a hit-stop on a hit; scripts/gun_view.gd); the change of
weapon has a stand-in motion and the shove has none yet.

`--players=N` is the menu's survivor count; without it a game started from
the shell has four places and NO bots (the tests rely on that). `--name=`
is who to play; a joiner given a name that is taken, or none, gets the
first free one without being asked.

To test a two-PC game alone, start the second PC with a window and let it
play by itself with the wander driver. It is a development aid for testing
alone on two PCs, not a game feature:

    godot --path . -- --join=ADDRESS --driver=res://tests/dev/wander_driver.gd

Add `--follow` and that second player follows you instead of wandering (and
makes for the safe room once you are in it or it is within 25 m of the door,
stands just inside, and closes the door when every other living player is
in): it
walks to you along the streets, stays within a few metres, and shoots barricades
down with you (without another living player it wanders as before):

    godot --path . -- --join=ADDRESS --driver=res://tests/dev/wander_driver.gd --follow

`--solo` starts a game alone; `--port=N` changes the port; `--seed=N` fixes
the first map seed of a solo or hosted run (default: a random one), so the
same run of cities comes back; `--sections=N` sets how many sections the run
has, 1 to 9 (default 5; a number outside is held to the nearest limit, and
anything else is ignored with a warning) on the host or a solo game, and
joining players are told it by the host; `--level=room` plays in the old
single room instead of a generated city, and `--room-pickups` lays a med kit
and an ammunition pile in that room (host or solo).

`--bench` (with `--solo`) is the asset bench, for judging a model at real size:
the old room with every wrapper scene in `scenes/models/` standing in a row
2.5 m apart, each labelled with its file name and size, beside a 1.8 m grey
reference box, with no zombies and the player 6 m back:

    godot --path . -- --solo --bench

`--gun-model=rifle` shows the rifle instead of the pistol in the player's hand.
Looks only: fire rate, damage and ammunition stay the pistol's.

    godot --path . -- --solo --level=room --gun-model=rifle

The pump shotgun (`data/weapons/shotgun.tres`) is one player's own choice,
sent to the host with the player, so every machine holds that weapon data
and the host judges a client's pellets by the shotgun's numbers and fire
rate:

    ./play.sh -s --primary shotgun                 # alone
    ./play.sh -H --primary shotgun                 # host; each joiner chooses its own
    godot --path . -- --solo --seed=7 --weapon=shotgun

The shotgun works its pump after every shot, throws the shell with the pump, and
reloads ONE shell at a time (R, or a pull on an empty gun): firing with a round
in the tube cancels the reload at once; a reload from empty chambers (a pump)
after the first shell, and nothing fires in that moment. Its numbers are
proposals (8 pellets of 13, 4.5 degrees, 0.9 s per shot, 6 in the tube, 36 spare, 30 m range).

The gun in the owner's view has code-driven feel (looks only, never sent to
other players): recoil, sway with the head turn, walk bob, a sprint pose, a
raise on spawn, a reload motion, an empty-click twitch, a muzzle flash and a
flying shell (`scripts/gun_view.gd`). The pistol is cut into a frame, slide and
magazine that kick, lock back on the last round and swap on a reload
(`scripts/gun_model.gd`). The shotgun is cut into a frame, a pump and a shell
(`assets/models/local/shotgun_parts.glb`): the pump slides back and forward after
every shot, and a reload brings one shell at a time up to the loading port while
the gun is rolled toward the player. Another player's shot shows as a brief light only.

## Test it (headless, no window)

    cd ~/Projects/deadends
    godot --headless --path . --import                                     # after adding a file with class_name or a model
    godot --headless --fixed-fps 60 --path . res://tests/test_runner.tscn  # all tests, about a second
    godot --headless --fixed-fps 60 --path . res://tests/test_runner.tscn -- zombie   # one file

The run ends with `RESULT: PASS` and exit status 0, or `RESULT: FAIL` and 1.
`--fixed-fps 60` runs the simulation as fast as the machine allows instead of
in real time. Each test file extends `TestCase`. The run must also print no line containing
`ERROR`: check the output for that, the exit status alone does not show it.
A test that wants no zombies of its own sets `spawner.max_alive = 0`, which
the game never writes.

The network test is a separate command. It hosts a game, starts a second copy
of the game as a client on the same machine, and plays both sides in real
time (about 25 s). Exit status 0 means both halves passed:

    godot --headless --path . -- --host --port=24601 --driver=res://tests/net/host_driver.gd

A second network test (about 20 s) covers a player joining after everyone has
died and then vanishing without leaving properly:

    godot --headless --path . -- --host --port=24611 --driver=res://tests/net/late_join_driver.gd

A third (about 15 s) fills the game with four players and checks a fifth
is told "The game is full" without loading the level:

    godot --headless --path . -- --host --port=24631 --driver=res://tests/net/full_driver.gd

`--driver=` also takes an absolute path to a script outside the project, for
a throwaway probe.

A fourth (about 25 s) hosts a generated city and checks a client builds the
same map and the same barricades, shoots one down through the host (each hit
worth what the host works out, 18 to destroy it), cannot cheat it down faster,
sees both mended by a round restart, and sees a zombie walk the streets:

    godot --headless --path . -- --host --port=24641 --driver=res://tests/net/city_driver.gd

A fifth (about 5 s) damages one barricade and destroys another on the host
BEFORE a client joins, and checks the client sees both as they are the moment
its own player exists:

    godot --headless --path . -- --host --port=24651 --driver=res://tests/net/barricade_late_driver.gd

A sixth (about 30 s) plays a two-section run (`--sections=2`, which the
driver sets itself) with a client: the host kills the client's player and
takes its own into the safe room and closes the door, and both machines must arrive on the same new
map (equal plan signatures, and section 2's), the client's player alive at
the new start with the new section's barricades whole; the client then
leaves and joins again in the same process (a late join without a third
process) and must arrive in section 2; both in the last safe room with its
door closed end the run on both machines:

    godot --headless --path . -- --host --port=24671 --driver=res://tests/net/section_driver.gd

A seventh (about 12 s) is about joining a run late. The host plays a
two-section run and starts three clients one after the other, each a new
process: one joins in the gap between a section's completion and the next map's
loading (which the test holds open for 4 s) and must follow
the host to section 2; one joins in section 2 after a barricade was hurt and
another destroyed, and must have that map and those barricades from the
moment its own player exists; one joins after the run is over, must be told
so, and must follow the host into a new run:

    godot --headless --path . -- --host --port=24681 --driver=res://tests/net/section_late_driver.gd

An eighth (about 15 s) is about the safe room's door. A client works it with
the use key and both machines must agree on it; the host must refuse door
messages from out of reach, for another section, in a flood, and once the
section is complete; closing it with everyone inside must end the section on
both; the next section must begin inside a start room whose door the client
opens; and a third process that joins later must find both doors as they
stand from the moment its own player exists:

    godot --headless --path . -- --host --port=24691 --driver=res://tests/net/safe_room_driver.gd

A ninth (about 15 s) is about the places in a game. The host plays a game of
three as Lynette, so Anthony and Jeff are bots; one client joins as Jeff and
must stand where the bot stood, facing as it faced, with its health; a second
asks for Jeff too and must get Anthony; a third must be told the game is
full; and when Jeff's machine leaves, a bot must take the place as it stood,
on the host and on the client that stayed:

    godot --headless --path . -- --host --port=24711 --driver=res://tests/net/slots_driver.gd

A tenth (about 25 s) hosts with the shotgun and starts a client with the
shotgun too: the client's 8 pellets must all be accepted by the host (each
worth 13, 104 for a shot), and a flood of hits (a generic request for 900 and
80 hit requests in one frame) may land only the burst allowance of 16, never
more:

    godot --headless --path . -- --host --port=24721 --driver=res://tests/net/shotgun_driver.gd

An eleventh (about 20 s) is about the two carried weapons. The host takes
its rifle in hand before a client joins with a rifle and a machete: the
client must see what the host holds; its rifle round must take 26 on the
host and, after it changes weapon, its machete swing 60; its shove must
slide the zombie 3 m on the host, unhurt; and ten shove messages in one
frame may move the zombie only once:

    godot --headless --path . -- --host --port=24731 --driver=res://tests/net/loadout_driver.gd

A twelfth (about 75 s) is about the host's count of a client's rounds. Three
clients in turn take a bot's place (the first must get the bot's
part-empty magazines) and fire a magazine, reload and fire another with the
pistol, the rifle, the shotgun (its reload cut short by a shot once) and the
sniper: the client's counts and the host's must be equal and nothing
refused. A reload dropped by a change of weapon must leave them equal, a
magazine at the sky must cost the host every round, and two cheats must gain
nothing: 30 hits sent with the host's magazine empty must not hurt the zombie,
and 10 reload requests in one frame must load one magazine, no sooner than
the reload takes:

    godot --headless --path . -- --host --port=24741 --driver=res://tests/net/ammo_driver.gd

Another (about 70 s) is about going down and being helped up. The host
plays a game of three as Anthony with Jeff and Lynette as bots, both put
down, and a client with the rifle takes Jeff's place: it must arrive down,
with Jeff's bleed-out, the pistol in hand on both machines, and see Lynette
down under her DOWN marker; while down it must not move, change weapon or
shove, its pistol must fire at the slower rate, and shot messages sent at
the standing rate must be refused beyond the bucket. The host's player
helps Lynette up and she, walking, helps the client up (the rifle back in
hand); the client, offered "Hold E  help Lynette up", helps her up after
exactly the revive time on the host, and a hold let go starts again from
zero; help requests from across the room, fifty in one frame, or for
itself while down gain nothing; with everyone down the run fails on both
machines, and a restart stands everyone up at full health:

    godot --headless --path . -- --host --port=24751 --driver=res://tests/net/downed_driver.gd

Another (about 45 s) is about the difficulty level. The host plays three
games one after another (normal, hard, expert), each joined by clients
started with a different `--difficulty`, which must play the host's level,
a late joiner and a restarted round included. On normal a client's pistol
spare rounds must stay endless through its reloads and its rifle's be counted,
on its machine and on the host's count; on hard every zombie must have the
hard health on the host and on both clients, the late joiner's too; on
expert the pistol's spare rounds must be counted, a reload past them must not
start, and a client pretending its pistol is endless must gain nothing on
the host:

    godot --headless --path . -- --host --port=24761 --driver=res://tests/net/difficulty_driver.gd

Another (about 45 s) is about med kits and ammunition piles. The host plays
a game of three on normal in the test room with its kit and pile (it sets
`--room-pickups` itself), takes a third pickup, and a client joins as Jeff:
it must find exactly the two still lying and carry the bot's kits (none);
holding the use action at the kit gives it one, holding it at the pile tops
up the host's count of its rifle (the pile stays) and its display follows; it heals the host's hurt player
(offered "Hold E to heal Anthony", healed after the hold time counted on the
host, the kit spent on both) and itself, and a hold let go spends nothing;
heal requests with no kit, from across the room and fifty in one frame gain
nothing beyond one heal; a restart puts the pickups and the starting kit back:

    godot --headless --path . -- --host --port=24771 --driver=res://tests/net/pickups_driver.gd

Another (about 10 s) is about a shot that crosses a restock. A client sends a
shove and fires one pistol shot in the same frame; the host restarts the round
the moment it judges that shove, so the shot reaches the host after its
restock: the host's count and the client's must both be a full magazine. A
shot after the restart must spend a round on both and land; restock answers
sent with no restock to answer must open nothing, neither before a shot nor
ahead of a second crossing restart:

    godot --headless --path . -- --host --port=24781 --driver=res://tests/net/restock_driver.gd

Another (about 40 s) is about the short protection after being helped up. On
normal (the baseline has none) a client's player is put down and the host's
player helps it up: host and client agree it is protected, with the host's
steps left, and that it then is not; the client forges the host's state
message to the host ten times claiming a long protection, which changes
nothing there (there is no client message that gives protection); and a
second client joining late, during a lengthened protection, already knows of
it in the call that adds its own player and sees it end:

    godot --headless --path . -- --host --port=24791 --driver=res://tests/net/protect_driver.gd

Another (about 30 s) is about taking pickups by holding the use action, on
the baseline in the test room with its kit and pile. A client joins as Jeff
and holds the use action at the kit: the host gives it after exactly the
2 s hold, counted on the host, and it is gone on both machines; it holds at
the pile with its rifle cut short: the host's count rises, the pile stays on
both, and a second hold gives nothing and the client's screen says
"Ammunition: Already used". Its take message sent ten times in one frame
takes nothing early and at most one kit, and every message of the host's
forged back to the host changes nothing. Then the client leaves, the bot in
Jeff's place is refused the pile too, and a second client takes the place
back from the bot: it finds the pile still there and the kit gone from the
moment its player exists, knows its place has used the pile, and its hold
gives nothing (the ERROR lines "not allowed" on the host are the forged
messages being refused):

    godot --headless --path . -- --host --port=24801 --driver=res://tests/net/pickup_hold_driver.gd

Another (about 25 s) is about the other players' status blocks, on normal in
the test room with four places. Two clients join as Jeff and Lynette, a third
later as Jessica, over her bot. Jeff fires a whole rifle magazine, reloads,
loses, gets back and uses his med kit: the host's status of him is its own
count at once, and Lynette's machine has the same within 1 s of the host's
count last changing (measured: about 0.25 s at most, the rate's wait); the
host sent about a dozen status messages for the thirty shots, the last one
exact. The host's player's rounds and a bot's reach Jeff the same way. Jeff's
forged status messages, to the host and passed on to Lynette, change nothing
(the ERROR lines "not allowed" are those being refused). The late joiner
already has every player's rounds, kits and Jeff's bleed-out when its own
player is made, shows no block for itself, keeps the bot's protection, and
Lynette's block for the place shows the newcomer's numbers:

    godot --headless --path . -- --host --port=24811 --driver=res://tests/net/status_driver.gd

A measurement, not a test: how often a player helped up by the bots goes down
again within 5 s, with clear-first and the protection off or on, on a real
city map with zombies spawning (one line per run and a summary):

    godot --headless --fixed-fps 60 --path . -- --solo --seed=424242 --difficulty=normal --players=2 \
        --driver=res://tests/dev/revive_measure_driver.gd --measure-mode=on --measure-runs=8

A picture of the running game, for checking layout without playing. Leave out
`--solo` for a picture of the menu; add `--screenshot-overview` to look
straight down on the whole map, north at the top:

    godot --path . -- --solo --screenshot=/abs/out.png --screenshot-seconds=12

That opens a window on the desktop (`DISPLAY=:0` from an agent shell). To
take it off-screen instead, with nothing appearing on the desktop:

    xvfb-run -a -s "-screen 0 1280x720x24" godot --path . --rendering-driver opengl3 \
        --resolution 1280x720 -- --solo --seed=7 --screenshot=/abs/out.png --screenshot-overview

## Layout

- `scripts/` code, `scenes/` the few hand-written `.tscn` files, `data/` item
  files (a new gun is a new `.tres` in `data/weapons/`) and the difficulty
  levels (`data/difficulty/`), `tests/` headless tests.
- `.godot/` is Godot's cache: ignored, rebuilt by `--import`.
- `*.gd.uid` files are Godot's and ARE committed.

## Conventions the code already depends on

- A game has places ("slots", `Net.SLOT_NAMES`), and a Player holds one
  (`Player.slot`). A bot is a Player whose id is below zero
  (`Net.bot_id(slot)`), moved on the host by its `BotBrain` child
  (`scripts/bot_brain.gd`) through the same intent variables a person's
  input sets. Ask `is_own()` for "the player this screen shows",
  `is_local()` for "this machine moves it" (true for bots on the host) and
  `is_bot()` for "no person". A person's player is still named after its
  machine's network id.
- Physics layers: 1 world, 2 players, 3 zombies, 4 barricades. Barricades
  (`scripts/barricade.gd`, breakable, shot down) are deliberately NOT on layer 1:
  the navmesh bake reads only layer 1 and zombie masks leave out layer 4, so
  zombies path and walk straight through them. Players' masks and the weapon's
  ray (`Weapon.HIT_MASK`) include layer 4, so players and bullets are stopped.
  Rubble stays on layer 1: it is the indestructible kind, and zombies go round.
- Anything that can be hurt has a child node named `Health` (`scripts/health.gd`);
  all damage goes through `Health.apply_damage()`.
- Damage has a kind: `apply_damage(amount, source, kind)`, kind defaulting to
  `Health.KIND_BULLET` (zombies use `KIND_MELEE`). `Health.accepts` lists the
  kinds that hurt; empty means all.
- Players are in group `players`, zombies in group `zombies`; both have `is_alive()`.
- A character acts on *intent* variables (`Player.move_intent`, `wants_fire`, ...).
  The keyboard is one source of intent; tests and bots are others.
- Networking (`scripts/net.gd`): the host decides the world; each machine
  decides only its own player's movement and aim. Only the host changes
  health, spawns or moves zombies, counts kills and restarts a round. Host
  code reaches the other machines with `Net.send_ready()`; a client reaches
  the host with `rpc_id(1, ...)` on an `any_peer` function that checks who
  sent it. Playing alone runs the same code as hosting.
- Joining: the host answers a connection with a welcome carrying the run's
  first seed, the section being played, the section count and the difficulty
  level (`Net.difficulty`, never changed during a game, so it needs no other
  message); the joiner
  works the map seed (`Net.map_seed`) out of them, and only then loads the
  level, builds it from that seed, and asks for the world (`request_world`,
  the last line of `Main._ready`). The host's answer starts with the section
  again, so a joiner the host moved on from while it loaded rebuilds first.
  A generated map must be finished before that line, and
  quickly: a machine silent for 2 to 3 s is dropped (`Net.PEER_TIMEOUT_*`).
- Sections (`scripts/sections.gd` has the rules, `scripts/main.gd` applies
  them): only the host decides a section is complete and loads the next. A
  new section rebuilds the `City` and navigation nodes in place on every
  machine (`Main._receive_section`); the level scene, the players (same
  node paths), the HUD and the network session stay. Something that should
  happen between sections (a score, loot) belongs in `Main.load_section`.
- The safe rooms (`scripts/safe_room.gd`; `Main/City/SafeRoom` ends a section,
  `Main/City/StartRoom` begins every section but the first): only the host
  moves a door. A client's use of it is a request with no figures but
  the section number; the host checks the sender's player is alive and in
  reach, that the door is not locked, that nobody stands in the doorway, and
  that the door did not change a moment ago. Both door messages carry the
  section number, because the next section's room takes the same node path.
- The use key is read as the player's `wants_use` intent (`Main._handle_use`),
  never from the keyboard by game rules, like every other input.
- Nodes that exchange messages must have the same path on every machine:
  players are `Main/Players/<network id>`, zombies `Main/ZombieSpawner/Z<n>`,
  barricades `Main/City/Barricade<n>`, the pickups `Main/Pickups`
  (`scripts/pickups.gd`; its messages carry the section number).
- Med kits (`Player.med_kits`) are the host's: given and spent only there,
  told to the owner alone (`Player._receive_med_kits`). Using one is the
  help act's HEAL kind (`scripts/help_acts.gd`): the request is the same
  `_submit_help` with the target's id (the sender's own id for a self-heal),
  and the host decides everything else from its own copies.
- Status blocks (`scripts/status_board.gd`, `Main/StatusBoard`): every
  machine keeps a `PlayerStatus` (`scripts/player_status.gd`) per player;
  the HUD's right-hand column (`scripts/status_block.gd`) only draws the
  others'. Health, down and protection come from each `Health`; rounds and
  kits from the host, which sends each player's to every machine but its
  owner (`_receive_status`, reliable) at most once per
  `StatusBoard.SEND_STEPS`, and to a late joiner before its player. The
  pictures are stand-ins in `scripts/status_looks.gd`.
- Hits on zombies and barricades (one rule set, `scripts/hit_rules.gd`): a
  client's shot sends `ZombieSpawner._request_hit(number)` or
  `Barricade._request_hit()` to the host with no figures. The host
  (`host_apply_hit` on each) requires a living player node for the sender
  (never id 0 or 1) with a weapon, a target that exists and is not dead or
  down, a shooter no further than the weapon's range plus `HitRules.RANGE_SLACK`
  (measured to the zombie, or to the barricade's near face), and payment:
  a blade's hit is a share of a shot (one over its `pellets`) from the sender's
  bucket; a gun's hit is a pellet of the shot message that went before it, or
  else a shot of its own. The bucket is kept in shots, not pellets, refilled
  at the fire rate of the gun in hand, holding one and a half extra shots
  (room for messages bunched by 50 ms of jitter either way); in shots, a
  change of weapon neither fills it again nor leaves too little for the
  other gun's first shot. The bucket is ONE per sender, shared by zombies
  and barricades (one gun). The damage is the sender's own weapon's; its
  kind is bullet for a gun and melee for a blade (a blade does not cut
  barricades: `Barricade.host_apply_hit` refuses it); the sender is the
  damage source. A `Health` with a
  `request_relay` (barricade, a client's zombie puppet) and the `Health` of a
  `Zombie` or `Player` take no generic `_request_damage` from clients.
- Ammunition (`scripts/player.gd`, "the host's count"): the host's copy of a
  client's two weapons is the true count. The client sends, with no figures,
  `Player._submit_fired()` once per gun shot (hit or miss, ahead of its
  hits), `_submit_reload()` when a reload begins and `_submit_held(place)`;
  all of these and the hit requests are reliable on channel 0, so they arrive
  in the order sent. A shot the host accepts costs a round and a shot's
  tokens; a shot or hit with the host's magazine empty is refused. A reload
  runs on the host's copy for the data file's time and takes nothing from the
  client; a shot arriving up to `Player.RELOAD_SLACK_STEPS` (0.15 s) before
  the host's reload ends completes it. The host sends the owner alone its
  count (`_receive_ammo`) after a refusal, at a reload's end, after a change of
  weapon, a restock or a join; never per shot. A shot refused leaves no
  pellets for hits sent after it. A restock (a new round or section) may
  cross shots still on their way: the owner, applying it, sends
  `_submit_restocked()` (no figures, the same channel), and until that
  arrives the host ignores that player's shot, hit and reload requests (they
  were sent for the rounds the restock replaced; `Player.awaits_restock`).
  The host's own player and the
  bots send nothing: their counts are the host's already.
- How zombies arrive: `scripts/waves.gd` decides when and how many by giving
  the spawner a `budget` to release for each wave;
  `scripts/zombie_spawner.gd` only makes them. `scripts/level_nav.gd` builds
  the navmesh (the map of where a zombie can stand) from the level's solid
  boxes; a level must call `LevelNav.bake(self)` after building its geometry,
  or zombies walk in straight lines.
- The city (`scripts/map/`): `city_plan.gd` works the layout out from the
  seed as plain data (which squares are street, the buildings, what each
  building side is, rubble, 0 to 2 barricades on the route, start, finish, route) and `city_builder.gd` turns
  it into boxes, one function per kind of piece. Neither may use the global
  random numbers: every machine has to build the same solid shapes.
  `Net.level` says whether a session is the city or the room; tests that
  were written for the room set `Net.next_level` before hosting.
- A windowed run (a screenshot, or playing) opens on the operator's screen and
  takes his mouse. Ask first.
- Models (`assets/models/`, credits in `CREDITS.md`) are reached only through
  wrapper scenes in `scenes/models/`; game code loads them by the path in a
  constant at the top of the using script (`Zombie.MODEL_SCENE_PATH`,
  `Player.PISTOL_MODEL_PATH`, `CityBuilder.DOOR_MODEL_PATH`). Headless runs
  load none of them (the old capsule/panel stays, and the tests rely on it).
  Swapping a model: put the new `.glb` under `assets/models/<author>/`, open its
  wrapper scene, replace the instanced model under `Fit`, and fix `Fit`'s
  transform so the contract holds: zombie feet at origin, facing -Z, 1.8 m
  tall; pistol grip at origin, barrel along -Z; door bottom centre at origin,
  2.4 m wide and tall, in the XY plane, front toward +Z. For the zombie also
  edit the four `ANIM_*` names at the top of `scripts/zombie_model.gd`.
  The couch wrapper's contract: bottom centre at origin, front toward +Z, 2.3 m
  wide, with one static collision box; the rifle's: grip at origin, barrel along
  -Z, 0.85 m long. Character and held-item models are visuals only; a
  static prop's wrapper may carry one simple static collision shape, and a prop
  in a networked level must be placed identically on every machine. A new wrapper scene in `scenes/models/` shows up on the
  `--bench` by itself, no code change.
- Every script opens with a `##` block: purpose, side effects, scope.

## Licence

Copyright (C) 2026 Anthony Valentine

This program is free software: you can redistribute it and/or modify it
under the terms of the GNU General Public License as published by the Free
Software Foundation, version 3. It is distributed in the hope that it will
be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. The full text is in
`LICENSE`.

In short: you may use, change and share this game, but any version you
pass on must come with its source under the same licence.

The models under `assets/models/` are other people's work, released by
them into the public domain (CC0). They are listed with their sources in
`assets/models/CREDITS.md` and stay CC0.

All other art in `assets/` (pictures, models, textures, sounds) was made
for this game with AI image and model generators, and is offered under
the Creative Commons Attribution-ShareAlike 4.0 International licence
(CC BY-SA 4.0, https://creativecommons.org/licenses/by-sa/4.0/): share and
change it freely, credit "Dead Ends", and pass your version on under the
same licence. Where the law gives AI-generated work no copyright, it is
simply free to use.
