# Changelog

KorwinEconomy's changes, newest first. Dates are ISO 8601. 1.0.0 was the first public release;
the versions before it were previews.

## [1.1.1] - 2026-11-30

Easier to find, even with the minimap button hidden.

### Added
- **KorwinEconomy in the game's Options > AddOns list**, with a button that opens its own
  Options tab.
- **KorwinEconomy in the minimap's add-on list** (the add-on compartment): click it to open or
  close the window. It stays there when the coin button is turned off.
- `/korwineconomy options` opens the Options tab.

## [1.1.0] - 2026-11-29

Disenchanting comes to KorwinEconomy: what gear is worth broken down, a tab to find gear worth
buying or crafting to disenchant, and a new Options tab.

### Added
- **Disenchant value** for anything that can be disenchanted (green, blue and purple weapons and
  armour): what its materials fetch from a vendor and at auction, shown as
  `Disenchant: 2c / 91c`. It appears as a line in the profession window when a recipe makes such
  an item, and as a full breakdown (each material and its chance) in the recipe and auction
  tooltips. The figures are averages over many disenchants, using the Classic rates, with
  Forever's own Greater Magic Essence from green weapons of item level 21 to 30. Enchanting
  materials sell to vendors for 1c, so the first figure is always small.
- **Disenchant tab**, with two lists:
  - *From the auction house*: items listed for less than their materials fetch at auction,
    most profit first. With the auction house open, click one to count every listing under that
    value and see what buying them all would make.
  - *From your professions*: your recipes ranked by what a craft makes when disenchanted, minus
    what it costs. Also in chat with `/korwineconomy de`.
- **Options tab**, every setting in one place, each with a line on what it does:
  - Block in the profession window
  - Disenchant value on the game's own item tooltips (bags, chat links, anywhere). **Off by
    default**; turn it on here.
  - List recipes with no price
  - Minimap button
  - Estimated vendor prices

### Changed
- "Block in the profession window" and "Also those with no price" moved from the Recipes tab to
  the Options tab.

### Fixed
- The Auction house tab kept showing its last reading when the window was reopened. It now reads
  Auctionator's prices again when they have changed or are more than five minutes old.
- `/korwineconomy estimates` and `/korwineconomy minimap` now update the open window.

Nothing changes for characters without Enchanting except that they can see the values too.

## [1.0.1] - 2026-11-29

The first release on CurseForge. Nothing changes in game: 1.0.0's upload to CurseForge was
refused over how its relations to Auctionator and ItemTree were named.

## [1.0.0] - 2026-11-29

The first public release.

- **Profit if sold to vendor** and **Buy below** in the profession window, under Auctionator's
  "To Craft / Profit" lines.
- **The KorwinEconomy window**, from the minimap button or `/korwineconomy`: every recipe you
  know ranked by what one craft earns, and the **Auction house** tab with what is listed under
  what a vendor pays, its listings counted and the profit on all of them.
- Vendor prices recorded at every merchant, with your reputation discount.
- No query of its own is ever sent to the auction house.

The 0.9 previews below led up to it.

## [0.9.5] - 2026-11-29

### Changed
- The Auction house tab counts listings instead of assuming them. Auctionator's database keeps
  one price an item, its lowest, so a row starts from that and says so ("lowest only"). Once the
  item's listings have been searched (click the row with the auction house open, and Auctionator
  lists it; or search for it in the auction house), every listing under what a vendor pays is
  counted, your own left out, and the row shows what buying all of them and selling them to a
  vendor would make. Rows are ranked by that. The listings are read from what the client already
  holds: the add-on still sends no query of its own.
- Versions are numbered 0.9.x until the first public release, 1.0.0.

## [0.9.4] - 2026-11-29

### Changed
- The Auction house tab no longer scans the auction house. It looks through Auctionator's
  own price database, as Auctionator's scans left it, and asks nothing of the auction house:
  no extra scan, and the auction house need not be open. Each row says how old Auctionator's
  price is. The tab reads the prices when first shown and again whenever Auctionator replaces
  them; "Look through prices again" does it by hand.

### Fixed
- The panel stopped building halfway in game: the column headings were given the word "LEFT"
  for a width. Rows, arrows and the status line were missing, the Recipes and Auction house
  tabs did nothing, and two notes lay over each other at the top right. The panel is now built
  whole or not at all, and a failure is said in chat.

## [0.9.3] - 2026-11-29

### Added
- An "Auction house" tab in the report panel. With the auction house open, it pages through
  everything listed and shows what is priced under what a vendor pays, the best gain for one
  first. With nothing like that, the five closest to a vendor's price. Clicking an item shows
  its listings through Auctionator. `/korwineconomy deals` starts a scan.
- A box in the panel, "Block in the profession window", that shows or hides the block there, as
  `/korwineconomy pane on|off` does.

### Fixed
- The two scroll buttons at the bottom of the panel showed empty boxes: the button font has no
  arrow characters. They now carry the game's own page arrows, and say what they do when
  hovered.

## [0.9.2] - 2026-11-29

### Added
- The logo: in the add-on list, beside the add-on's name, and at the top of the report panel,
  with the version under the name.
- `## IconTexture`, `## Author`, `## X-Category` and `## X-License` in the `.toc`.

### Changed
- The report panel is a little taller, to make room for the logo.

## [0.9.1] - 2026-11-28

### Added
- A button on the minimap that opens the report. Shift-drag moves it round the minimap;
  `/korwineconomy minimap` hides it.
- The report is a window: every known recipe ranked by what one craft earns, sold to a vendor,
  at auction, or the better of the two. Click a recipe to open it in the profession window,
  hover for the breakdown. The wheel and two buttons scroll the list.
- A "Read next" button in the window, which opens the next profession the add-on has not read.
- `/korwineconomy` opens the window. `/korwineconomy chat` keeps the report in chat.
- The add-on's own log (`/korwineconomy debug log`), kept across `/reload`. It also holds every
  Lua error from any add-on and every action the client blocks.
- Five seconds after login the add-on asks the client whether a profession's recipes can be had
  without a window being open. If they can, nothing has to be clicked at all.

## [0.9.0] - 2026-11-28

The first day, never published.

### Added
- The block in the profession window, under Auctionator's "To Craft / Profit" lines:
  profit if sold to a vendor, and the most to pay for each auction-bought reagent. Hovering
  shows every reagent's auction and vendor price and which one is used.
- `/korwineconomy`: the known recipes ranked by profit, and how many rows to show.
- Vendor prices recorded at merchants, exactly as charged; Auctionator's and ItemTree's where
  the add-on has none.
- Reading the open profession, and remembering each profession read, per character.
- `/korwineconomy scan`: reads what is open, then opens one profession not read yet,
  in the key press that ran the command.

- Gathering entries are left out of the profit list: nothing is crafted from them.
- `debug api` tries the documented call for listing recipes every way it might be meant.

### Fixed
- Saved data was lost at `/reload`: the client was handed nothing to save.
- The scan stopped after professions that were not read: the spell book's index was confused
  with a position.
- Characters of one name on different realms were filed together.

### Removed
- Opening professions from a timer. The client allows it only in a key press
  or a click, so it was refused every time and said so in chat.
