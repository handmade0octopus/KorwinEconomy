<!-- The description for the project page on CurseForge: paste everything under this line into
     the description editor (Markdown). Not shipped with the add-on. The pictures load from
     GitHub (art/screenshots on main): keep those files there, or the page shows broken images. -->

> "I can tell you what would happen if Azeroth were a land of true gnomish capitalism. A poor level-1 peasant would pull a Basic Campfire out of his bags, buy a stack of Spider Sausages, and head to the steps of the Auction House to sell hot Spider Sausages. After a month, he’d already have two campfires; after a year, his own stall in the Trade District; and after ten years, a chain of inns from Booty Bay to Dalaran."
>
> — JKM

**KorwinEconomy** is a crafting and auction-house profit helper for **World of Warcraft: Forever**. It works beside **Auctionator** and answers the questions Auctionator does not.

![Your recipes, ranked by profit if sold to a vendor](https://raw.githubusercontent.com/handmade0octopus/KorwinEconomy/main/art/screenshots/recipes-by-vendor.png)

## What it does

- **Profit if sold to vendor**, right in the profession window, under Auctionator's "To Craft / Profit" lines.
- **Buy below**: the most you can pay for each reagent and still make a profit.
- **Every recipe you know, ranked** by what one craft earns: sold to a vendor, at auction (after the 5% cut), or whichever is better. Click a recipe to open it.
- **Auction house bargains**: items listed under what a vendor pays for them. Click one with the auction house open and every listing under the vendor price is counted, with the profit from buying them all.

- **Disenchant value** for gear that can be disenchanted: what its materials fetch from a vendor and at auction.

Reagents are priced at the cheaper of the auction house and a vendor, with your reputation discount included. Vendor prices are recorded at every merchant you visit.

![Your recipes, ranked by profit if sold at auction](https://raw.githubusercontent.com/handmade0octopus/KorwinEconomy/main/art/screenshots/recipes-by-auction.png)

![Auction house: items listed under what a vendor pays, some with their listings counted](https://raw.githubusercontent.com/handmade0octopus/KorwinEconomy/main/art/screenshots/auction-house.png)

## How to use it

- Open a profession and select a recipe: the profit lines appear under Auctionator's.
- Click the **coin button on the minimap** (or type `/korwineconomy`) for the KorwinEconomy window, with its **Recipes** and **Auction house** tabs.
- Open each of your professions once so the add-on learns your recipes; the **Read next** button in the window does it one click at a time.

KorwinEconomy never queries the auction house itself. It only reads what Auctionator and the game already have, so it adds no load and no waiting.

## Requirements

- **Auctionator** (recommended) for auction prices.
- **ItemTree** (optional) to estimate vendor prices you have not seen at a merchant yet.

## Bugs and ideas

On [GitHub](https://github.com/handmade0octopus/KorwinEconomy/issues). For a bug, please include what `/korwineconomy debug log` shows.

Source code: [github.com/handmade0octopus/KorwinEconomy](https://github.com/handmade0octopus/KorwinEconomy), MIT licence.
