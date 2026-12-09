# Hiligaynon wording still needed

The app shows Hiligaynon (Ilonggo) as a language. **No Hiligaynon text in this
list has been written yet.** It must come from a native speaker, not from a
machine translation, because farmers will read and hear these words.

Until a key has a Hiligaynon entry in `lib/l10n/app_hil.arb`:

- the screen shows the **English** text (Flutter's fallback to the template language);
- read-aloud speaks the **Filipino** text with the Filipino phone voice
  (no phone ships a Hiligaynon voice), unless a recorded Hiligaynon clip exists
  (see `docs/READ_ALOUD.md`).

## How to add a confirmed translation

1. Add `"key": "Hiligaynon text"` to `lib/l10n/app_hil.arb` (keep `{placeholders}` exactly as in English).
2. Run `flutter gen-l10n` (or any `flutter run`/`build`).
3. Tick the row below and note who checked it.

## Also needs a native-speaker check

- Spoken numbers understood by voice input (`lib/services/voice_input/spoken_number.dart`):
  isa, duha, tatlo, apat, lima, anom, pito, walo, siyam, napulo, gatos/ginatos, libo,
  and the linkers "ka", "kag". Speech recognition has no Hiligaynon model, so it
  listens with the Filipino one; check how it spells these words when a farmer says them.
- Commodity names (`name_hil` in the backend catalogue) are left blank until confirmed.

## Strings added in the redesign (stage 1)

| Key | English | Filipino | Hiligaynon (to write) |
|---|---|---|---|
| `readAloud` | Read to me | Basahin sa akin | |
| `readAloudStop` | Stop reading | Itigil ang pagbasa | |
| `readAloudSetting` | Read-aloud button | Button na nagbabasa nang malakas | |
| `readAloudSettingHint` | A speaker button on each screen reads the main words aloud. | May speaker button sa bawat screen na nagbabasa ng mahahalagang salita. | |
| `readAloudSlow` | Speak slowly | Dahan-dahang magsalita | |
| `voiceInputUnavailable` | Voice input is not available on this phone. Please type instead. | Hindi gumagana ang pagsasalita sa phone na ito. Paki-type na lang. | |
| `voiceNumberNotHeard` | No number heard. Please try again or use the number pad. | Walang narinig na numero. Subukan ulit o gamitin ang number pad. | |
| `voiceListening` | Listening… tap to stop | Nakikinig… pindutin para huminto | |
| `voiceSpeak` | Say it instead of typing | Sabihin sa halip na i-type | |
| `numberPadDelete` | Delete | Burahin | |
| `unitKg` | kilo | kilo | |
| `unitSako` | sack | sako | |
| `unitKaing` | basket | kaing | |
| `unitTali` | bundle | tali | |
| `unitPiece` | piece | piraso | |
| `unitTray` | tray | tray | |
| `unitDozen` | dozen | dosena | |
| `unitHead` | head | ulo | |
| `unitBanyera` | tub | banyera | |
| `unitCrate` | crate | kahon | |
| `unitLiter` | liter | litro | |
| `sectorCrops` | Crops | Pananim | |
| `sectorFish` | Fish | Isda | |
| `sectorLivestock` | Livestock | Hayop | |
| `pickWhatYouSell` | What are you selling? | Ano ang ibebenta mo? | |
| `pickTapAPicture` | Tap the picture of your product. | Pindutin ang larawan ng iyong produkto. | |
| `pickSearchHint` | Search, or tap the microphone | Maghanap, o pindutin ang mikropono | |
| `pickCouldNotLoad` | Could not load the product list | Hindi ma-load ang listahan ng produkto | |
| `pickNothingFound` | Nothing found. Try another word. | Walang nakita. Subukan ang ibang salita. | |
| `freshCaughtJustNow` | Caught just now | Kahuhuli lang | |
| `freshCaughtHoursAgo` | {count, plural, =1{Caught 1 hour ago} other{Caught {count} hours ago}} | {count, plural, =1{Nahuli 1 oras na ang nakaraan} other{Nahuli {count} oras na ang nakaraan}} | |
| `freshCaughtDaysAgo` | {count, plural, =1{Caught 1 day ago} other{Caught {count} days ago}} | {count, plural, =1{Nahuli 1 araw na ang nakaraan} other{Nahuli {count} araw na ang nakaraan}} | |
| `freshHarvestedToday` | Harvested today | Inani ngayong araw | |
| `freshHarvestedYesterday` | Harvested yesterday | Inani kahapon | |
| `freshHarvestedDaysAgo` | {count, plural, =1{Harvested 1 day ago} other{Harvested {count} days ago}} | {count, plural, =1{Inani 1 araw na ang nakaraan} other{Inani {count} araw na ang nakaraan}} | |
| `quickSellTitle` | Sell | Magbenta | |
| `quickSellPosted` | Posted! Buyers near you can see it now. | Naipost na! Makikita na ito ng mga mamimili malapit sa iyo. | |
| `quickSellPhotoTitle` | Take a photo | Kumuha ng litrato | |
| `quickSellPhotoHelp` | Take a photo of what you are selling, today. | Kunan ng litrato ang ibebenta mo, ngayong araw. | |
| `quickSellWhatHelp` | Tap the picture of what you are selling. | Pindutin ang larawan ng ibebenta mo. | |
| `quickSellHowMuchTitle` | How much do you have? | Ilan ang mayroon ka? | |
| `quickSellHowMuchHelp` | How much do you have? Pick the unit, then the number. | Ilan ang mayroon ka? Piliin ang sukat, saka ang numero. | |
| `quickSellPriceHelp` | What is your price for each one? | Magkano ang presyo mo sa bawat isa? | |
| `quickSellDaPriceSpoken` | The DA market price today is | Ang presyo sa palengke ngayon ayon sa DA ay | |
| `quickSellYouReceiveSpoken` | You will receive | Matatanggap mo ang | |
| `quickSellTakePhoto` | Take photo | Kumuha ng litrato | |
| `quickSellRetake` | Take again | Kunan ulit | |
| `quickSellNext` | Next | Susunod | |
| `quickSellChoose` | Choose | Pumili | |
| `quickSellChange` | Change | Palitan | |
| `quickSellPost` | Post | I-post | |
| `quickSellWhenHarvested` | When was it harvested? | Kailan inani? | |
| `quickSellWhenCaught` | When was it caught? | Kailan nahuli? | |
| `quickSellJustCaught` | Just now | Ngayon lang | |
| `quickSellCaughtThisMorning` | This morning | Kaninang umaga | |
| `quickSellToday` | Today | Ngayon | |
| `quickSellYesterday` | Yesterday | Kahapon | |
| `quickSellTwoDaysAgo` | 2 days ago | 2 araw na | |
| `quickSellPriceTitle` | Price for 1 {unit} | Presyo sa 1 {unit} | |
| `quickSellNoDaPrice` | No DA price for this product today. | Walang presyo ng DA para sa produktong ito ngayon. | |
| `quickSellAboveCeiling` | Above the legal price limit of {price}. Please lower your price. | Lampas sa legal na presyo na {price}. Pakibaba ang presyo mo. | |
| `quickSellStepOf` | Step {step} of {total} | Hakbang {step} sa {total} | |
| `quickSellDaPrice` | DA market price: {range} per {unit} | Presyo sa palengke (DA): {range} bawat {unit} | |
| `quickSellDaPriceDate` | DA report of {date} | Ulat ng DA noong {date} | |
| `quickSellDaPriceOld` | No DA report today. Last report: {date} | Walang ulat ng DA ngayon. Huling ulat: {date} | |
| `quickSellSuggested` | Suggested farm price: {range} | Mungkahing presyo sa bukid: {range} | |
| `quickSellSaleTotal` | Sale: {amount} | Benta: {amount} | |
| `quickSellCommission` | BagsakAni {rate}: {amount} | BagsakAni {rate}: {amount} | |
| `quickSellYouReceive` | You receive {amount} | Matatanggap mo: {amount} | |
| `needsTitle` | What I need | Mga kailangan ko | |
| `needsHelp` | Say what you need, even ahead of time. We look for farmers near you who have it. | Sabihin ang kailangan mo, kahit maaga pa. Hahanapan ka namin ng magsasaka malapit sa iyo. | |
| `needsCouldNotLoad` | Could not load your list | Hindi ma-load ang listahan mo | |
| `needsEmpty` | Nothing yet. Tap "Add what I need". | Wala pa. Pindutin ang "Idagdag ang kailangan ko". | |
| `needsAdd` | Add what I need | Idagdag ang kailangan ko | |
| `needsAddHelp` | Pick the product, how much, and when you need it. | Piliin ang produkto, ilan, at kailan mo kailangan. | |
| `needsPickTitle` | What do you need? | Ano ang kailangan mo? | |
| `needsWhen` | When do you need it? | Kailan mo kailangan? | |
| `needsTomorrow` | Tomorrow | Bukas | |
| `needsIn3Days` | In 3 days | Sa loob ng 3 araw | |
| `needsNextWeek` | Next week | Sa susunod na linggo | |
| `needsHowOften` | How often? | Gaano kadalas? | |
| `needsOnce` | Once | Isang beses | |
| `needsWeekly` | Every week | Bawat linggo | |
| `needsDaily` | Every day | Araw-araw | |
| `needsSave` | Save | I-save | |
| `needsStatusLooking` | Looking | Hinahanap | |
| `needsStatusPartial` | Partly found | May nakita, kulang pa | |
| `needsStatusMatched` | Found | Nakita na | |
| `needsStatusClosed` | Closed | Sarado na | |
| `simpleHomeHello` | Hello, {name}! | Kumusta, {name}! | |
| `simpleHomeQuestion` | What do you want to do? | Ano ang gusto mong gawin? | |
| `simpleHomeSell` | Sell | Magbenta | |
| `simpleHomeBuy` | Buy | Bumili | |
| `simpleHomeSellSpoken` | Green button: sell your harvest or catch. | Berdeng button: ibenta ang ani o huli mo. | |
| `simpleHomeBuySpoken` | Orange button: buy from farmers. | Kahel na button: bumili sa mga magsasaka. | |
| `simpleHomeNeed` | What I need | Mga kailangan ko | |
| `simpleHomeNeedHint` | Tell us ahead, we find a farmer | Sabihin nang maaga, hahanapan ka namin | |
| `simpleHomeNeedSpoken` | What I need: tell us what you need and we find a farmer. | Mga kailangan ko: sabihin ang kailangan mo at hahanapan ka namin ng magsasaka. | |
| `simpleHomeHarvest` | My harvest | Aking ani | |
| `simpleHomeHarvestHint` | Your products and orders | Ang mga produkto at order mo | |
| `simpleHomeHarvestSpoken` | My harvest: your products and orders. | Aking ani: ang mga produkto at order mo. | |
| `readAloudPrice` | Price: | Presyo: | |
| `readAloudPer` | per | bawat | |
| `readAloudSeller` | Seller: | Nagbebenta: | |
| `buyHomeSpoken` | Tap a product picture to see it. To find a product, use the search box or the microphone. | Pindutin ang larawan ng produkto para makita ito. Para maghanap, gamitin ang search box o ang mikropono. | |
| `sellerDashboardSpoken` | This is your store. Tap Add product to sell something. Orders shows who bought from you. | Ito ang iyong tindahan. Pindutin ang Magdagdag ng produkto para magbenta. Nasa Orders kung sino ang bumili sa iyo. | |

## Sign-in strings (Supabase + Google, 2026-12-09)

| Key | English | Filipino | Hiligaynon (to write) |
|---|---|---|---|
| `continueWithGoogle` | Continue with Google | Magpatuloy gamit ang Google | |
| `orUseYourEmail` | or use your email | o gamitin ang iyong email | |
| `useANewPasswordNotYourOldOne` | Use a new password, not your old one. | Gumamit ng bagong password, hindi ang luma. | |
| `finishYourProfile` | Finish your profile | Tapusin ang iyong profile | |
| `finishYourProfileHint` | Tell us your name, your birthday, and if you want to buy or sell. You do this only once. | Sabihin ang iyong pangalan, kaarawan, at kung gusto mong bumili o magbenta. Isang beses mo lang ito gagawin. | |
| `saveAndContinue` | Save and continue | I-save at magpatuloy | |
| `useAnotherAccount` | Use another account | Gumamit ng ibang account | |
| `checkYourEmail` | Check your email | Tingnan ang iyong email | |
| `resetLinkSentMessage` | If this email has an account, we sent it a link. Open the link on this phone to set a new password. | Kung may account ang email na ito, nagpadala kami ng link. Buksan ang link sa teleponong ito para maglagay ng bagong password. | |
| `sendResetLink` | Send reset link | Ipadala ang reset link | |
| `sendTheLinkAgain` | Send the link again | Ipadala muli ang link | |
| `setANewPassword` | Set a new password | Maglagay ng bagong password | |
| `setANewPasswordHint` | Type your new password two times. | I-type ang bagong password nang dalawang beses. | |
| `phoneCheckedByTownOffice` | Your town agriculture office (MAO) checks your phone number when they verify you. No text message is needed. | Ang agriculture office ng inyong bayan (MAO) ang magche-check ng iyong numero kapag bine-verify ka nila. Hindi kailangan ng text message. | |
| `phoneNotCheckedYet` | Not checked yet by your town office | Hindi pa nache-check ng inyong munisipyo | |
