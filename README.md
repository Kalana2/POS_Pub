<p align="center"><img src="assets/auxin-labs-logo.png" alt="Auxin Labs" width="360"></p>

# Auxin POS: releases

A point-of-sale system for restaurants in Sri Lanka: dine-in, takeaway, cafés and bakeries. Made by Auxin Labs.

- Works inside the restaurant without internet, on one Windows PC, and opens full screen by itself when Windows starts.
- Prints kitchen (KOT) and bar (BOT) tickets, bills and receipts on 80 mm thermal printers.
- Money records cannot be changed quietly. Every change is logged.
- The database is encrypted and backed up off site, so a lost or stolen PC does not lose or leak the shop's records.
- The owner can check sales from home.

## Download

The latest version is **0.12.1**. Download `POS-Setup-0.12.1.exe` from the [latest release](../../releases/latest). Every version and what changed in it is listed under [Releases](../../releases).

Before running it, check the file is the one we published. In PowerShell:

```powershell
Get-FileHash .\POS-Setup-0.12.1.exe
```

The SHA-256 must match the one in the release notes.

Every setup file is installed and checked on a clean Windows PC before it becomes the latest release. The results are under [Actions](../../actions/workflows/install-test.yml).

## What it needs

- A PC with Windows 11 Pro and all updates installed, on all the time the restaurant is open.
- Microsoft Edge (already part of Windows), for the full-screen cashier screen.
- An administrator account on the PC for installing. The setup installs everything else itself.
- Internet only for the off-site backup. The POS keeps working without it.

## Installing and updating

Our installation team installs the POS at each restaurant and sets it up with the owner.

- **New restaurant:** run the setup as administrator. It asks once for a recovery passphrase, which the owner keeps safe away from the restaurant.
- **Updating:** run the new setup over the old version. All data is kept. If anything goes wrong, the setup puts the old version and its data back by itself.
- The setup file is not signed yet. Windows may say "Windows protected your PC": choose **More info**, then **Run anyway**.

## Trial and licence

A new restaurant gets a **14-day free trial**. After that a licence key from Auxin Labs is needed:

- On day 14 without a key, new orders stop. Open orders can still be paid.
- On day 30 the POS locks until a key is entered. No data is ever removed. Entering the key unlocks it at once.
- The admin finds the restaurant's **shop code** in **Settings → Licence** and sends it to us. The key we send back works only for that restaurant.

## Support

Installation and support are done by Auxin Labs, by phone or visit.
