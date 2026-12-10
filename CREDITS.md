# Credits

## 3D models

The cyberpunk cast and buildings are by **Quaternius** ([quaternius.com](https://quaternius.com)),
released under [CC0 1.0](http://creativecommons.org/publicdomain/zero/1.0/), downloaded from
[Poly Pizza](https://poly.pizza) as GLB:

- Cyberpunk Game Kit robots: [Robot Enemy](https://poly.pizza/m/1gNo5ezvmr),
  [Robot Enemy Legs Gun](https://poly.pizza/m/lFZfDh2hzP), [Robot Enemy Large](https://poly.pizza/m/mPDR0L5uKx),
  [Robot Enemy Large Gun](https://poly.pizza/m/mWojM4i2IH),
  [Robot Enemy Flying Gun](https://poly.pizza/m/UDTM6X1y9a) (the raiders), Turret Teleporter (their spawn pads)
- Street punks: [Punk](https://poly.pizza/m/BTALZymknF) (the riflemen) and
  [Punk](https://poly.pizza/m/djXoqejw6w) (the tower gunners), holding a
  [Scifi Smg](https://poly.pizza/m/NHYaHnTNIM) and a [Scifi Pistol](https://poly.pizza/m/U0Q1BrKL1y)
- Toon Shooter: [Character Hazmat](https://poly.pizza/m/z3TSQYx1Kn) (the flamer)
- Spike Platform (the spike trap)
- [Geodesic Dome](https://poly.pizza/m/T7Ge6maWq4) (your base, its glass lit cyan)
- [Cyberpunk Platform](https://poly.pizza/m/ctQ5CDmraQ) and [Cyberpunk Platform](https://poly.pizza/m/dHymLbsOMY) (the launcher map's floating platforms)
- The level tiles' portraits (Palmkeep/Resources/Portraits) are renders of the robot models above, made with tools/assets/render_portraits.py.
- Sci-fi props: Scifi Pod (the gun tower), Barrier Single (walls),
  Shipping Container, Container Small, Container Red and Barrier Fixed (market and wreckage)
- [Mech](https://poly.pizza/m/o3Ps8z8ByP) (the Palm Guard mech; its frog pilot swapped for the
  cyan punk)
- [Turret Gun](https://poly.pizza/m/hThPXDCbwl) (the turret)
- [Scifi Kit](https://poly.pizza/m/b6otgtfVoe) (the robots' core, recoloured; the board's floor
  panels and corner pylons; the crate, energy cell, terminal, container, pod, laser and shelf props)
- [Roof Antenna](https://poly.pizza/m/Fbdg52kqJ6) and [Roof Radar](https://poly.pizza/m/V7XQDxF8JC)
  (board props)
- Spaceships: [Spaceship](https://poly.pizza/m/PQzePrvBCD) (ShipPlayer) and
  [Spaceship](https://poly.pizza/m/uCeLfsdmNP) (ShipEnemy, from Ultimate Spaceships)
- Street dressing: [Cyberpunk Signs](https://poly.pizza/m/rsZJjigt1X) (neon and holo signs),
  [Street Light](https://poly.pizza/m/nFwrlcLvM5), [Air Conditioner](https://poly.pizza/m/amFuyE3IF6),
  [Dumpster](https://poly.pizza/m/PKsbolkZSr), [Antenna](https://poly.pizza/m/OuHQCigiUR) (the dish),
  [Exploding Barrel](https://poly.pizza/m/1orHe0kCc1), [Pipes](https://poly.pizza/m/LqinclZKTn),
  [Trashcan Large](https://poly.pizza/m/eYNKnGlhon) and [TV](https://poly.pizza/m/mBGTVozH1u) (the relay box)

The towers of Neon City (round the launcher) and its hover cars are by **Kenney** ([kenney.nl](https://kenney.nl)), also CC0, from
Poly Pizza: City Kit [Skyscraper](https://poly.pizza/m/BwEXdOoUSO), [Skyscraper](https://poly.pizza/m/JTsKOSB23Y),
[Skyscraper](https://poly.pizza/m/XST1j6kYsL), [Skyscraper](https://poly.pizza/m/obYD8hWLTZ) and
[Large Building](https://poly.pizza/m/h7Jaq7bqMq) (recoloured for night), and Space Kit
[Space Craft Speeder](https://poly.pizza/m/mlQBUQRUpM) (the hover car).

The night skyline on Neon City's horizon is cut from **Shanghai Bund** by **Greg Zaal** on
**Poly Haven** ([polyhaven.com/a/shanghai_bund](https://polyhaven.com/a/shanghai_bund)), CC0: the
Pudong skyline strip, its sky darkened to the city's violet, twice round the horizon (once mirrored)
(`tools/assets/make_city_skyline.sh` rebuilds `Resources/Textures/city_skyline.jpg`).

The market's pallets come from the **KayKit Medieval Hexagon Pack 1.0** by **Kay Lousberg**
([kaylousberg.com](https://kaylousberg.com)), also CC0.

`tools/assets/import_kaykit.py` converts them to the USDZ files in `Palmkeep/Resources/Models`
(rescaled, clips laid out on one timeline). Thank you, Quaternius, Kenney and Kay.

The neon longbow, the arrow and the kite are Palmkeep's own (`tools/assets/build_assets.py` and
`Models.swift`).

## Music

Every track is [CC0 1.0](http://creativecommons.org/publicdomain/zero/1.0/), from
[OpenGameArt](https://opengameart.org). Each fight plays the next battle track; the menu and
overtime tracks take turns.

- Menu: [Electric City, part 1](https://opengameart.org/content/electric-city) and
  [Corrupt Data Stream](https://opengameart.org/content/corrupt-data-stream) by **Tsorthan Grove**
- Battle: [Electric City, part 2](https://opengameart.org/content/electric-city) by **Tsorthan Grove**,
  [Neon Hyperdrive](https://opengameart.org/content/neon-hyperdrive) by **Adiutorium**,
  [Open Warfare](https://opengameart.org/content/open-warfare) by **Ruskerdax** and
  [Net Infiltration](https://opengameart.org/content/net-infiltration) by **vitalezzz**
- Overtime: [Cyber Runner](https://opengameart.org/content/cyber-runner-music) by **Luis Zuno
  (ansimuz)** and [The Rush](https://opengameart.org/content/the-rush) by **tebruno99**

`tools/fetch_music.sh` downloads them and encodes them for the app. Thank you, Tsorthan, Adiutorium,
Ruskerdax, vitalezzz, Luis and tebruno99.

Sound effects are Palmkeep's own (`tools/make_sounds.py`).

## Font

Two typefaces, both under the SIL Open Font License 1.1 and bundled unmodified:

- [Chakra Petch](https://github.com/m4rc1e/Chakra-Petch) by Cadson Demak (Regular, Medium, SemiBold,
  Bold): all the text you read. [Licence](Palmkeep/Resources/Fonts/ChakraPetch-OFL.txt).
- [Orbitron](https://github.com/theleagueof/orbitron) by Matt McInerney / The League of Moveable
  Type (Bold, Black): the logo, titles and numbers. [Licence](Palmkeep/Resources/Fonts/Orbitron-OFL.txt).
