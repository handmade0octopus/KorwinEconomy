# KorwinEconomy

<img src="art/logo.jpg" alt="KorwinEconomy" width="180" align="right">

> "I can tell you what would happen if Azeroth were a land of true gnomish capitalism. A poor
> level-1 peasant would pull a Basic Campfire out of his bags, buy a stack of Spider Sausages, and
> head to the steps of the Auction House to sell hot Spider Sausages. After a month, he’d already
> have two campfires; after a year, his own stall in the Trade District; and after ten years, a
> chain of inns from Booty Bay to Dalaran."
>
> — JKM

**KorwinEconomy** is a crafting and auction-house profit helper for **World of Warcraft: Forever**.
It works beside [Auctionator] and answers the questions Auctionator does not:

- **What does a craft earn when sold to a vendor?** Shown in the profession window, under
  Auctionator's own "To Craft / Profit" lines.
- **What is the most I can pay for a reagent** and still make a profit?
- **Which of my recipes earn the most?** Every recipe you know, ranked, in one window.
- **What is listed on the auction house under what a vendor pays for it,** and how much would
  buying all of it and selling it to a vendor make?
- **What is a piece of gear worth disenchanted?** For anything that can be disenchanted, what
  its materials fetch from a vendor and at auction.

Reagents are priced at the cheaper of the auction house and a vendor, with your reputation
discount included.

![Your recipes, ranked by profit if sold to a vendor](art/screenshots/recipes-by-vendor.png)

<details>
<summary>More screenshots</summary>

![Your recipes, ranked by profit if sold at auction](art/screenshots/recipes-by-auction.png)

![Auction house: items listed under what a vendor pays, some with their listings counted](art/screenshots/auction-house.png)

</details>

## Install

- **CurseForge app:** choose *World of Warcraft* → *Forever*, search for **KorwinEconomy**, install.
  Updates come the same way.
- **By hand:** download the zip from [the releases](https://github.com/handmade0octopus/KorwinEconomy/releases)
  and unpack it into `World of Warcraft\_forever_\Interface\AddOns`, so that
  `Interface\AddOns\KorwinEconomy\KorwinEconomy.toc` exists. Restart the game if it was running.

**Recommended:** [Auctionator], for auction prices; without it the add-on still works with vendor
prices and says what is missing. **Optional:** [ItemTree], which lets the add-on estimate vendor
prices you have not seen at a merchant yet.

## How to use it

### In the profession window

Select a recipe. Under Auctionator's lines you will see:

    Profit if sold to vendor: 96c
    Buy below: Stonescale Eel 2s 16c

For a craft that makes gear you can disenchant, a third line shows what the materials of one
disenchant fetch, from a vendor and at auction: `Disenchant: 2c / 91c`. (Enchanting materials
sell to vendors for 1c, so the first figure is always small.)

That is Stonescale Oil, with the eel at 1s 20c on the auction house and the vial at 34c from a
vendor: one craft costs 1s 54c and makes two oils a vendor pays 1s 25c each. **Buy below** is the
most you can pay for the eel before the craft stops making money.

Hover the lines for the full breakdown: every reagent's auction and vendor price, which one is
used, and the buy-below prices for a vendor sale and for an auction sale.

### The KorwinEconomy window

Click the coin button on the minimap, pick KorwinEconomy in the minimap's add-on list, or type
`/korwineconomy`. Its settings are also reachable from the game's own **Options > AddOns >
KorwinEconomy**, or `/korwineconomy options`, so you can always find them, even with the coin
button turned off. The window has four tabs.

**Recipes**: every recipe you know, ranked by what one craft earns.

- **Vendor / Auction / Best** choose the ranking: sold to a vendor, sold at auction (after the
  auction house's 5% cut), or whichever is better.
- **Click a recipe** to open it in the profession window; **hover** for the breakdown.
- **Read next: <profession>** teaches the add-on a profession it has not seen yet (see below).

**Auction house**: what is listed under what a vendor pays.

- The list comes from Auctionator's own price database, as its scans left it. That keeps only the
  lowest price of each item, from its last scan, so a row first says **lowest only** and counts the
  gain on one; that listing may have sold since. The list is read again when you open the window
  if Auctionator's prices changed or are more than five minutes old.
- With the auction house open, **click an item**. Auctionator lists it, and KorwinEconomy counts
  every listing under the vendor price (your own left out). The row then shows what buying all of
  them and selling them to a vendor makes, for example **+2s 40c for 45**, and the list is ranked
  by that. Items you search for in the auction house yourself are counted too.
- A **+** after the count means the game had not sent every listing yet: scroll Auctionator's
  list to the end.
- If nothing is under a vendor's price, the five closest items are shown instead.
- KorwinEconomy never queries the auction house itself: it only reads what Auctionator and the
  game already have. Scan in Auctionator for fresh prices.

**Disenchant**: two lists.

- *From the auction house*: items listed under what their materials fetch disenchanted, at
  auction after the cut, the most to make first. As on the Auction house tab, a row starts from
  Auctionator's lowest price, and clicking it with the auction house open counts every listing
  under that value.
- *From your professions*: your recipes by what one craft makes disenchanted, less its cost. Only
  gear can be disenchanted, so for an alchemist or a cook this list is empty, and says so.

**Options**: the lines in the profession window; the disenchant value on the game's own item
tooltips (off until you turn it on); recipes with no price in the list; the minimap button;
estimated vendor prices.

Drag the window by its background, scroll with the mouse wheel or the arrows, close it with `Esc`.
Shift-drag the minimap button to move it.

### Teaching it your recipes

The game only tells add-ons about the profession whose window is open, and only lets an add-on
open a profession when you click or press a key. So the add-on remembers every profession window
you open, per character, across sessions: **open each profession once** and you are set. The
**Read next** button opens the next one you have not opened yet, one click each. Newly learned
recipes are picked up the next time you open that profession.

### Commands

| Command | |
|---|---|
| `/korwineconomy` | open or close the window (`/keconomy` for short) |
| `/korwineconomy deals` | open the Auction house tab |
| `/korwineconomy chat` | the recipe ranking in chat (`ah`, `best`, `de`, `all` for the other rankings) |
| `/korwineconomy scan` | open the next profession not read yet |
| `/korwineconomy options` | open the Options tab |
| `/korwineconomy minimap` | hide or show the minimap button |
| `/korwineconomy pane on\|off` | the lines in the profession window |
| `/korwineconomy estimates on\|off` | estimated vendor prices from ItemTree |
| `/korwineconomy forget <item>\|all` | forget recorded vendor prices |
| `/korwineconomy debug` | where each price comes from, for the selected recipe |
| `/korwineconomy debug log` | what the add-on did lately, for bug reports |

## Where the prices come from

| Price | Source |
|---|---|
| Auction | Auctionator's last scanned price, through its published interface for add-ons |
| Vendor, recorded | KorwinEconomy notes what you are charged at every merchant you open: exact, discount included |
| Vendor, from Auctionator | what Auctionator noted at merchants |
| Vendor, estimated | ItemTree's list price with your Stormwind discount; a last resort, marked as an estimate |

Items a merchant sells in packs count per item (5 Leaded Vials for 1s 80c is 36c a vial). A
reagent nothing could be priced for leaves the craft unpriced: nothing is guessed.

To find which items Auctionator has prices for, KorwinEconomy reads the keys of Auctionator's
price table for your realm; each price is then asked through Auctionator's published interface.
Nothing in Auctionator's data is ever changed. If a future Auctionator stores its data differently,
the Auction house tab says it cannot read it, and the rest of KorwinEconomy keeps working.

## Problems and ideas

Please open an [issue](https://github.com/handmade0octopus/KorwinEconomy/issues). For a bug,
include what `/korwineconomy debug log` shows: the add-on keeps its own log, and every Lua error
too.

## For developers

    KorwinEconomy.toc   what the game loads, in order
    Core.lua            namespace, saved variables, log, events, slash commands
    Money.lua           copper to text
    Prices.lua          auction and vendor prices, merchants
    Recipe.lua          one craft: cost, profits, buy-below prices; where the known recipes come from
    Pane.lua            the lines and tooltip in the profession window
    Report.lua          the chat report, reading the next profession, diagnostics
    Auction.lua         the Auction house tab: Auctionator's prices, counted listings
    Disenchant.lua      what an item disenchants into, and what that is worth
    Panel.lua           the minimap button and the window
    Media\Logo.tga      the logo, made from art\logo.jpg by tools\build_logo.py
    tests\              the test suite and its stand-in for the game client
    tools\              build and diagnostic scripts
    deploy.ps1          copies the add-on into a game folder
    release.ps1         builds the zip a player downloads

    py -3.13 tests\run.py                                   run the tests
    powershell -ExecutionPolicy Bypass -File deploy.ps1     copy into the game, then /reload

The tests run the add-on inside an embedded Lua 5.1, the game's dialect, against a stand-in for the
parts of the client it uses; they need the `lupa` package (`pip install lupa`). The add-on's own
files keep to plain ASCII, because the game's fonts lack many characters. Releases are made from a
Git tag; [RELEASING.md](RELEASING.md) has the steps.

## Licence

MIT, see [LICENSE](LICENSE). The logo is the add-on's mark: use it to talk about KorwinEconomy, not
for anything else.

[Auctionator]: https://www.curseforge.com/wow/addons/auctionator
[ItemTree]: https://www.curseforge.com/wow/addons/itemtree
