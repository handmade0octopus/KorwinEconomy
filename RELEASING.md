# Releasing KorwinEconomy

A release is a Git tag. Pushing a tag such as `v1.0.1` runs `.github/workflows/release.yml`, which
builds the zip with the BigWigs packager, publishes a GitHub release with it, and uploads it to
CurseForge. The CurseForge app then offers the update to everyone who installed the add-on.

## Each release

1. Put the new version in `## Version` in `KorwinEconomy.toc` and at the top of `CHANGELOG.md`.
2. Check:

       py -3.13 tests\run.py
       powershell -ExecutionPolicy Bypass -File release.ps1

   `release.ps1` builds `dist\KorwinEconomy-v<version>.zip` as a player would get it, and stops
   if a tracked file would end up in the download without belonging there (the packager ships
   everything not ignored in `.pkgmeta`).
3. Commit, tag, push:

       git commit -am "KorwinEconomy <version>"
       git tag -a v<version> -m "KorwinEconomy <version>"
       git push origin main --follow-tags

4. Watch the run on the repository's *Actions* tab (or `gh run watch`). Then on CurseForge, check
   the new file on the project's *Files* page: flavour **Forever**, game version **1.60.1**. The
   packager reads that from `## Interface: 16001`; should it ever pick wrongly, set it in the
   workflow with `-g 1.60.1`.

## CurseForge, once

1. <https://authors.curseforge.com> → *Create Project* → World of Warcraft → *Addon*:

   | Field | |
   |---|---|
   | Name | KorwinEconomy |
   | Summary | Crafting and auction-house profit for WoW: Forever, beside Auctionator |
   | Category | Professions (also Auction & Economy) |
   | Licence | MIT License |
   | Logo | `art\logo.jpg` |
   | Description | everything in `CURSEFORGE.md` under its first comment |
   | Source | `https://github.com/handmade0octopus/KorwinEconomy` |
   | Issues | `https://github.com/handmade0octopus/KorwinEconomy/issues` |

   For the project's *Images* tab, upload the three files in `art\screenshots\`; the description
   in `CURSEFORGE.md` already shows them, loaded from GitHub. CurseForge reviews
   a new project before it appears in search, usually within a day or two.
2. Once the project exists, note its **Project ID** (the *About Project* box), and make an API
   token: profile → *API Tokens* (<https://legacy.curseforge.com/account/api-tokens>).
3. On GitHub, the repository's *Settings* → *Secrets and variables* → *Actions*:
   - *Secrets* → `CF_API_KEY` = the token
   - *Variables* → `CURSEFORGE_PROJECT_ID` = the project id

   or put both in `.env` (next to the `.toc`; git ignores it) and run
   `powershell -ExecutionPolicy Bypass -File tools\set_secrets.ps1`, which sets them for you.
4. *Actions* → *Package and release* → *Run workflow*, **choosing the newest tag** (not `main`:
   from an untagged commit the packager makes an alpha build): uploads that release to CurseForge.
   Every later tag uploads by itself.
5. The relations to **Auctionator** and **ItemTree** come from `.pkgmeta`, by slug (CurseForge
   refuses numeric ids there: 1.0.0's upload failed so).

## By hand, if ever needed

`dist\KorwinEconomy-v<version>.zip` from `release.ps1` can be uploaded on the CurseForge project's
*Files* page, for WoW: Forever 1.60.1, with the new section of `CHANGELOG.md` as the changelog.

## A new logo

Replace `art\logo.jpg` with a square picture, then `py -3.13 tools\build_logo.py`; commit both.
