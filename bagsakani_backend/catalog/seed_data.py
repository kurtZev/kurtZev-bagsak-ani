"""
Starter catalogue for Western Visayas: crops, fish and seafood, livestock.

Rules kept on purpose:
* name_hil / name_krj stay blank. Hiligaynon and Kinaray-a names are added
  only after a native speaker confirms them.
* unit_kg only where the unit has a standard weight (milled rice: 50 kg sako).
  A kaing, banyera or palay sack varies, so it does not convert.
* price_aliases say where each commodity appears in price reports:
    "DA:<text>"  any DA Daily Price Index (NCR and the regions). Matched as a
                 substring of "<SECTION> > <row>", case-insensitive.
    "R6:<text>"  any DA Daily Price Index: the row (without its section) starts
                 with <text>. Written against Western Visayas' short names.
    "PSA:<text>" PSA OpenSTAT farmgate commodity label, exact (dots stripped).
  Rows saying "Imported" never match unless the alias says "Imported", so a
  local farmer is compared with local prices.
"""

H = 'HARVEST_DATE'
C = 'CATCH_TIME'
L = 'LIVE_ANIMAL'
P = 'PRODUCED_DATE'

DAY = 24


def c(code, sector, group, en, fil, unit, units=None, shelf_days=3, fact=H, rule='OPEN',
      cold=False, unit_kg=None, subs=(), aliases=(), order=0):
    return {
        'code': code,
        'sector': sector,
        'group': group,
        'name_en': en,
        'name_fil': fil,
        'default_unit': unit,
        'allowed_units': list(units or [unit]),
        'unit_kg': dict(unit_kg or {}),
        'shelf_life_hours': int(shelf_days * DAY),
        'freshness_fact': fact,
        'sale_rule': rule,
        'needs_cold_chain': cold,
        'substitutes': list(subs),
        'price_aliases': list(aliases),
        'picture': f'commodities/{code}.png',
        'sort_order': order,
    }


CR, FI, LI = 'CROPS', 'FISHERIES', 'LIVESTOCK'

COMMODITIES = [
    # ── Rice and grains ─────────────────────────────────────────────────────
    c('palay', CR, 'rice_grains', 'Palay (unmilled rice), dry', 'Palay', 'kg', ['kg', 'sako'], 180,
      aliases=['PSA:Palay [Paddy] Other Variety, dry (conv. to 14% mc)', 'PSA:Palay [Paddy] Fancy, dry (conv. to 14% mc)']),
    c('rice-regular-milled', CR, 'rice_grains', 'Rice, regular milled', 'Bigas (regular milled)', 'kg', ['kg', 'sako'], 180,
      unit_kg={'sako': 50}, subs=['rice-well-milled'],
      aliases=['DA:LOCAL COMMERCIAL RICE > Regular Milled']),
    c('rice-well-milled', CR, 'rice_grains', 'Rice, well milled', 'Bigas (well milled)', 'kg', ['kg', 'sako'], 180,
      unit_kg={'sako': 50}, subs=['rice-regular-milled', 'rice-premium'],
      aliases=['DA:LOCAL COMMERCIAL RICE > Well Milled']),
    c('rice-premium', CR, 'rice_grains', 'Rice, premium', 'Bigas (premium)', 'kg', ['kg', 'sako'], 180,
      unit_kg={'sako': 50}, subs=['rice-well-milled'],
      aliases=['DA:LOCAL COMMERCIAL RICE > Premium']),
    c('rice-glutinous', CR, 'rice_grains', 'Glutinous rice', 'Malagkit', 'kg', ['kg', 'sako'], 180,
      unit_kg={'sako': 50}, aliases=['DA:LOCAL COMMERCIAL RICE > Glutinous']),
    c('corn-yellow-grain', CR, 'rice_grains', 'Corn, yellow (dried grain)', 'Mais (dilaw, butil)', 'kg', ['kg', 'sako'], 90,
      aliases=['PSA:Corngrain [Maize] Yellow, matured']),
    c('corn-white-grain', CR, 'rice_grains', 'Corn, white (dried grain)', 'Mais (puti, butil)', 'kg', ['kg', 'sako'], 90,
      aliases=['PSA:Corngrain [Maize] White, matured']),
    c('corn-sweet', CR, 'rice_grains', 'Sweet corn (fresh cob)', 'Mais (sweet corn)', 'kg', ['kg', 'piece'], 3,
      subs=['corn-white-cob'], aliases=['DA:Corn (Yellow) Cob', 'R6:Corn (Yellow)', 'PSA:Green Corn (Maize, green), Yellow']),
    c('corn-white-cob', CR, 'rice_grains', 'White corn (fresh cob)', 'Mais (puti, sariwa)', 'kg', ['kg', 'piece'], 3,
      subs=['corn-sweet'], aliases=['DA:Corn (White) Cob', 'R6:Corn (White)', 'PSA:Green Corn (Maize, green), White']),
    c('mungbean', CR, 'rice_grains', 'Mung bean (dried)', 'Munggo', 'kg', ['kg', 'sako'], 180,
      aliases=['DA:Mungbean', 'R6:Mungbean', 'PSA:Mongo [Mungbean], green, shiny']),
    c('peanut', CR, 'rice_grains', 'Peanut (with shell)', 'Mani', 'kg', ['kg', 'sako'], 60,
      aliases=['DA:Peanut Dry with Shell', 'PSA:Peanut, with shell, dry']),

    # ── Lowland vegetables ──────────────────────────────────────────────────
    c('tomato', CR, 'vegetables', 'Tomato', 'Kamatis', 'kg', ['kg', 'kaing'], 5,
      aliases=['DA:LOWLAND VEGETABLES > Tomato', 'R6:Tomato', 'PSA:Tomato']),
    c('eggplant', CR, 'vegetables', 'Eggplant', 'Talong', 'kg', ['kg', 'kaing'], 5,
      aliases=['DA:> Eggplant', 'R6:Eggplant', 'PSA:Eggplant, long, purple']),
    c('ampalaya', CR, 'vegetables', 'Bitter gourd', 'Ampalaya', 'kg', ['kg', 'kaing'], 5,
      aliases=['DA:Bitter Gourd (Ampalaya)', 'R6:Ampalaya', 'PSA:Ampalaya fruit [Bitter gourd]']),
    c('sitaw', CR, 'vegetables', 'String beans', 'Sitaw', 'kg', ['kg', 'tali'], 3,
      subs=['habichuelas'], aliases=['DA:Pole Sitao', 'R6:Pole Sitao', 'PSA:Sitao [Stringbeans]']),
    c('okra', CR, 'vegetables', 'Okra', 'Okra', 'kg', ['kg', 'tali'], 3,
      aliases=['DA:> Okra', "PSA:Okra [Lady's finger]"]),
    c('squash', CR, 'vegetables', 'Squash', 'Kalabasa', 'kg', ['kg', 'piece'], 21,
      aliases=['DA:> Squash', 'R6:Squash', 'PSA:Squash fruit']),
    c('upo', CR, 'vegetables', 'Bottle gourd', 'Upo', 'kg', ['kg', 'piece'], 7,
      aliases=['DA:Bottle Gourd (Upo)', 'PSA:Upo [Bottle gourd]']),
    c('patola', CR, 'vegetables', 'Sponge gourd', 'Patola', 'kg', ['kg', 'piece'], 5,
      aliases=['DA:Sponge Gourd (Patola)', 'PSA:Patola, Native']),
    c('sigarilyas', CR, 'vegetables', 'Winged bean', 'Sigarilyas', 'kg', ['kg', 'tali'], 3,
      aliases=['DA:Winged Beans (Sigarilyas)', 'PSA:Sigarilyas [Winged beans]']),
    c('cucumber', CR, 'vegetables', 'Cucumber', 'Pipino', 'kg', ['kg', 'kaing'], 5,
      aliases=['DA:Cucumber, Native/Local', 'PSA:Cucumber']),
    c('green-papaya', CR, 'vegetables', 'Green papaya (for cooking)', 'Papaya (hilaw)', 'kg', ['kg', 'piece'], 7,
      aliases=['DA:Papaya (Green)', 'PSA:Papaya, green']),
    c('chili-green', CR, 'vegetables', 'Green chili (long)', 'Siling haba', 'kg', ['kg'], 5,
      subs=['chili-red'], aliases=['DA:Chilli (Green), Local', 'R6:Chilli (Green), Local', 'PSA:Pepper, finger']),
    c('young-jackfruit', CR, 'vegetables', 'Young jackfruit', 'Langka (hilaw)', 'kg', ['kg', 'piece'], 5,
      aliases=['PSA:Jackfruit, young']),
    c('banana-blossom', CR, 'vegetables', 'Banana blossom', 'Puso ng saging', 'piece', ['piece', 'kg'], 3,
      aliases=['PSA:Banana Blossom']),

    # ── Leafy greens ────────────────────────────────────────────────────────
    c('kangkong', CR, 'leafy_greens', 'Water spinach', 'Kangkong', 'tali', ['tali', 'kg'], 2,
      subs=['camote-tops', 'pechay-native'], aliases=['PSA:Kangkong [Swamp cabbage]']),
    c('pechay-native', CR, 'leafy_greens', 'Native pechay', 'Petsay', 'kg', ['kg', 'tali'], 2,
      subs=['mustasa', 'kangkong'], aliases=['DA:Native Pechay', 'R6:Native Pechay', 'PSA:Pechay, native']),
    c('mustasa', CR, 'leafy_greens', 'Mustard greens', 'Mustasa', 'kg', ['kg', 'tali'], 2,
      subs=['pechay-native'], aliases=['PSA:Mustard']),
    c('saluyot', CR, 'leafy_greens', 'Jute leaves', 'Saluyot', 'tali', ['tali', 'kg'], 2,
      aliases=['DA:Jute Leaves/Spinach (Saluyot)', 'PSA:Saluyot']),
    c('malunggay', CR, 'leafy_greens', 'Moringa leaves', 'Malunggay', 'tali', ['tali', 'kg'], 2,
      aliases=['PSA:Malunggay leaves']),
    c('camote-tops', CR, 'leafy_greens', 'Sweet potato tops', 'Talbos ng kamote', 'tali', ['tali', 'kg'], 2,
      subs=['kangkong'], aliases=['PSA:Camote tops']),
    c('alugbati', CR, 'leafy_greens', 'Malabar spinach', 'Alugbati', 'tali', ['tali', 'kg'], 2,
      aliases=['PSA:Alugbati']),
    c('spring-onion', CR, 'leafy_greens', 'Spring onion', 'Dahon ng sibuyas', 'tali', ['tali', 'kg'], 3,
      aliases=['PSA:Spring onion']),

    # ── Highland vegetables ─────────────────────────────────────────────────
    c('cabbage', CR, 'highland_vegetables', 'Cabbage', 'Repolyo', 'kg', ['kg', 'piece', 'sako'], 14,
      subs=['pechay-baguio'], aliases=['DA:Cabbage (Scorpio), Local', 'R6:Cabbage (Scorpio)', 'PSA:Cabbage']),
    c('pechay-baguio', CR, 'highland_vegetables', 'Chinese cabbage (pechay Baguio)', 'Petsay Baguio', 'kg', ['kg'], 5,
      subs=['cabbage'], aliases=['DA:Pechay Baguio, Local', 'R6:Pechay Baguio', 'PSA:Chinese cabbage (Wongbok, Pechay Baguio)']),
    c('carrots', CR, 'highland_vegetables', 'Carrots', 'Karot', 'kg', ['kg', 'sako'], 21,
      aliases=['DA:Carrots, Local', 'R6:Carrots, Local', 'PSA:Carrot']),
    c('potato', CR, 'highland_vegetables', 'Potato', 'Patatas', 'kg', ['kg', 'sako'], 30,
      aliases=['DA:White Potato, Local', 'R6:White Potato, Local', 'PSA:Potato']),
    c('habichuelas', CR, 'highland_vegetables', 'Baguio beans', 'Habitsuelas', 'kg', ['kg'], 4,
      subs=['sitaw'], aliases=['DA:Habichuelas/Baguio Beans, Local', 'R6:Habichuelas/Baguio Beans, Local', 'PSA:Habitchuelas [Snap beans]']),
    c('chayote', CR, 'highland_vegetables', 'Chayote', 'Sayote', 'kg', ['kg', 'sako'], 14,
      aliases=['DA:Chayote, Local', 'R6:Chayote', 'PSA:Chayote fruit']),
    c('bell-pepper', CR, 'highland_vegetables', 'Bell pepper', 'Bell pepper', 'kg', ['kg'], 7,
      aliases=['DA:Bell Pepper (Green), Local', 'R6:Bell Pepper (Green), Local', 'PSA:Pepper, bell']),
    c('lettuce', CR, 'highland_vegetables', 'Lettuce', 'Litsugas', 'kg', ['kg'], 3,
      aliases=['DA:Lettuce (Romaine), Local', 'R6:Lettuce (Romaine)', 'PSA:Lettuce']),
    c('cauliflower', CR, 'highland_vegetables', 'Cauliflower', 'Koliplor', 'kg', ['kg'], 5,
      subs=['broccoli'], aliases=['DA:Cauliflower, Local', 'R6:Cauliflower, Local', 'PSA:Cauliflower']),
    c('broccoli', CR, 'highland_vegetables', 'Broccoli', 'Brokoli', 'kg', ['kg'], 4,
      subs=['cauliflower'], aliases=['DA:Broccoli, Local', 'R6:Broccoli, Local', 'PSA:Broccoli']),
    c('celery', CR, 'highland_vegetables', 'Celery', 'Kintsay', 'kg', ['kg', 'tali'], 5,
      aliases=['DA:Celery, Local', 'R6:Celery', 'PSA:Celery']),
    c('radish', CR, 'highland_vegetables', 'Radish', 'Labanos', 'kg', ['kg'], 7,
      aliases=['DA:Radish, Local', 'PSA:Radish']),

    # ── Spices ──────────────────────────────────────────────────────────────
    c('onion-red', CR, 'spices', 'Red onion', 'Sibuyas (pula)', 'kg', ['kg', 'sako'], 60,
      aliases=['DA:Red Onion, Local', 'R6:Red Onion, Local', 'PSA:Onion, red creole (Bermuda red)']),
    c('onion-shallot', CR, 'spices', 'Shallot (native onion)', 'Sibuyas Tagalog', 'kg', ['kg'], 60,
      subs=['onion-red'], aliases=['PSA:Onion, red shallot (Sibuyas Tagalog)']),
    c('garlic', CR, 'spices', 'Garlic, native', 'Bawang (native)', 'kg', ['kg'], 90,
      aliases=['DA:Garlic, Native/Local', 'R6:Garlic, Native/Local', 'PSA:Garlic, dried bulb']),
    c('ginger', CR, 'spices', 'Ginger', 'Luya', 'kg', ['kg'], 30,
      aliases=['DA:Ginger, Local', 'R6:Ginger, Local', 'PSA:Ginger, Native']),
    c('chili-red', CR, 'spices', 'Red chili (siling labuyo)', 'Siling labuyo', 'kg', ['kg'], 5,
      subs=['chili-green'], aliases=['DA:Chilli (Red), Local', 'R6:Chilli (Red), Local', 'PSA:Chili pepper fruit (Siling labuyo)']),
    c('calamansi', CR, 'spices', 'Calamansi', 'Kalamansi', 'kg', ['kg', 'kaing'], 10,
      aliases=['DA:FRUITS > Calamansi', 'R6:Calamansi', 'PSA:Calamansi']),

    # ── Root crops ──────────────────────────────────────────────────────────
    c('camote', CR, 'root_crops', 'Sweet potato', 'Kamote', 'kg', ['kg', 'sako'], 21,
      aliases=['DA:Sweet Potato (Yellow)', 'PSA:Camote [Sweet potato]']),
    c('cassava', CR, 'root_crops', 'Cassava', 'Kamoteng kahoy', 'kg', ['kg', 'sako'], 3,
      aliases=['PSA:Cassava for food, fresh tubers']),
    c('gabi', CR, 'root_crops', 'Taro', 'Gabi', 'kg', ['kg', 'sako'], 14,
      aliases=['PSA:Gabi for sinigang, Tagalog [Taro]']),
    c('ube', CR, 'root_crops', 'Purple yam', 'Ube', 'kg', ['kg', 'sako'], 30,
      aliases=['PSA:Ubi [Greater yam]']),
    c('singkamas', CR, 'root_crops', 'Jicama', 'Singkamas', 'kg', ['kg'], 14,
      aliases=['PSA:Singkamas [Turnip]']),

    # ── Fruits ──────────────────────────────────────────────────────────────
    c('mango-carabao', CR, 'fruits', 'Mango, Carabao (Guimaras mango)', 'Mangga (Carabao)', 'kg', ['kg', 'kaing'], 5,
      aliases=['DA:Mango Carabao Variety', 'R6:Mango (Carabao)', 'PSA:Mango Carabao, green']),
    c('banana-saba', CR, 'fruits', 'Banana, saba', 'Saging na saba', 'kg', ['kg', 'piece'], 7,
      aliases=['DA:Banana (Saba)', 'R6:Banana (Saba)', 'PSA:Banana Saba, green']),
    c('banana-lakatan', CR, 'fruits', 'Banana, lakatan', 'Saging na lakatan', 'kg', ['kg'], 5,
      subs=['banana-latundan'], aliases=['DA:Banana (Lakatan)', 'R6:Banana (Lakatan)', 'PSA:Banana Lakatan, green']),
    c('banana-latundan', CR, 'fruits', 'Banana, latundan', 'Saging na latundan', 'kg', ['kg'], 5,
      subs=['banana-lakatan'], aliases=['DA:Banana (Latundan)', 'R6:Banana (Latundan)', 'PSA:Banana Latundan, green']),
    c('papaya-ripe', CR, 'fruits', 'Papaya, ripe', 'Papaya (hinog)', 'kg', ['kg', 'piece'], 4,
      aliases=['DA:Papaya Solo Variety', 'R6:Papaya', 'PSA:Papaya Solo']),
    c('pineapple', CR, 'fruits', 'Pineapple', 'Pinya', 'piece', ['piece', 'kg'], 7,
      aliases=['DA:Pineapple', 'PSA:Pineapple native']),
    c('watermelon', CR, 'fruits', 'Watermelon', 'Pakwan', 'kg', ['kg', 'piece'], 14,
      aliases=['DA:Watermelon', 'R6:Watermelon', 'PSA:Watermelon']),
    c('melon', CR, 'fruits', 'Melon', 'Milon', 'kg', ['kg', 'piece'], 7,
      aliases=['DA:FRUITS > Melon', 'R6:Melon', 'PSA:Muskmelon']),
    c('pomelo', CR, 'fruits', 'Pomelo', 'Suha', 'kg', ['kg', 'piece'], 21,
      aliases=['DA:Pomelo', 'R6:Pomelo', 'PSA:Pomelo']),
    c('jackfruit-ripe', CR, 'fruits', 'Jackfruit, ripe', 'Langka (hinog)', 'kg', ['kg', 'piece'], 4,
      aliases=['PSA:Jackfruit, ripe']),
    c('avocado', CR, 'fruits', 'Avocado', 'Abukado', 'kg', ['kg'], 5,
      aliases=['DA:FRUITS > Avocado', 'R6:Avocado', 'PSA:Avocado']),
    c('lanzones', CR, 'fruits', 'Lanzones', 'Lansones', 'kg', ['kg', 'kaing'], 5,
      aliases=['PSA:Lanzones']),
    c('rambutan', CR, 'fruits', 'Rambutan', 'Rambutan', 'kg', ['kg'], 4,
      aliases=['PSA:Rambutan']),
    c('guyabano', CR, 'fruits', 'Soursop', 'Guyabano', 'kg', ['kg', 'piece'], 4,
      aliases=['DA:Guyabano', 'PSA:Guayabano [Soursop]']),
    c('coconut-mature', CR, 'fruits', 'Coconut, mature', 'Niyog', 'piece', ['piece'], 30,
      aliases=['PSA:Coconut matured']),
    c('coconut-buko', CR, 'fruits', 'Young coconut (buko)', 'Buko', 'piece', ['piece'], 7,
      aliases=["PSA:Coconut green, young 'buko'"]),

    # ── Fish (fresh) ────────────────────────────────────────────────────────
    c('bangus', FI, 'fish', 'Milkfish', 'Bangus', 'kg', ['kg', 'banyera'], 1, C, cold=True,
      subs=['tilapia'], aliases=['DA:Milkfish (Bangus)', 'R6:Bangus', 'PSA:Milkfish']),
    c('tilapia', FI, 'fish', 'Tilapia', 'Tilapia', 'kg', ['kg', 'banyera'], 1, C, cold=True,
      subs=['bangus'], aliases=['DA:> Tilapia', 'R6:Tilapia', 'PSA:Tilapia']),
    c('galunggong', FI, 'fish', 'Round scad', 'Galunggong', 'kg', ['kg', 'banyera'], 1, C, cold=True,
      subs=['tamban', 'alumahan'], aliases=['DA:Roundscad (Galunggong), Local', 'R6:Galunggong, Local', 'PSA:Roundscad (Galunggong)']),
    c('tamban', FI, 'fish', 'Sardines', 'Tamban', 'kg', ['kg', 'banyera'], 1, C, cold=True,
      subs=['galunggong'], aliases=['DA:Sardines (Tamban), Local', 'R6:Sardines (Tamban)', 'PSA:Bali sardinella (Tamban)']),
    c('tulingan', FI, 'fish', 'Frigate tuna', 'Tulingan', 'kg', ['kg', 'banyera'], 1, C, cold=True,
      subs=['tambakol'], aliases=['DA:Bonito (Frigate Tuna)', 'R6:Bonito (Frigate Tuna)', 'PSA:Frigate tuna (Tulingan)']),
    c('alumahan', FI, 'fish', 'Indian mackerel', 'Alumahan', 'kg', ['kg', 'banyera'], 1, C, cold=True,
      subs=['galunggong'], aliases=['DA:Indian Mackerel (Alumahan), Local', 'R6:Alumahan (Indian Mackerel)', 'PSA:Indian mackerel (Alumahan)']),
    c('tambakol', FI, 'fish', 'Yellowfin tuna', 'Tambakol', 'kg', ['kg'], 1, C, cold=True,
      subs=['tulingan'], aliases=['DA:Yellow-Fin Tuna (Tambakol), Local', 'R6:Tambakol (Yellow-Fin Tuna), Local', 'PSA:Yellowfin tuna (Tambakol/Bariles)']),
    c('pampano', FI, 'fish', 'Pompano', 'Pampano', 'kg', ['kg'], 1, C, cold=True,
      aliases=['DA:Pompano (Pampano), Local', 'R6:Pampano, Local']),
    c('lapu-lapu', FI, 'fish', 'Grouper', 'Lapu-lapu', 'kg', ['kg'], 1, C, cold=True,
      aliases=['PSA:Grouper (Lapu-lapu)']),
    c('dalagang-bukid', FI, 'fish', 'Fusilier (dalagang-bukid)', 'Dalagang-bukid', 'kg', ['kg', 'banyera'], 1, C, cold=True,
      aliases=['PSA:Caesio (Dalagang-bukid)']),
    c('dilis', FI, 'fish', 'Anchovies (fresh)', 'Dilis', 'kg', ['kg', 'banyera'], 1, C, cold=True,
      aliases=['PSA:Anchovies (Dilis)']),

    # ── Crustaceans and shellfish ───────────────────────────────────────────
    c('sugpo', FI, 'shellfish', 'Tiger prawn', 'Sugpo', 'kg', ['kg'], 1, C, cold=True,
      subs=['suahe'], aliases=['PSA:Tiger prawn']),
    c('suahe', FI, 'shellfish', 'White shrimp', 'Suahe', 'kg', ['kg'], 1, C, cold=True,
      subs=['sugpo'], aliases=['DA:Suahe (White Shrimp), Local', 'PSA:White shrimp']),
    c('vannamei', FI, 'shellfish', 'Vannamei shrimp', 'Hipon (vannamei)', 'kg', ['kg'], 1, C, cold=True,
      subs=['suahe'], aliases=['PSA:P. Vannamei']),
    c('alimango', FI, 'shellfish', 'Mud crab (live)', 'Alimango', 'kg', ['kg'], 2, C, cold=True,
      subs=['alimasag'], aliases=['PSA:Mudcrab']),
    c('alimasag', FI, 'shellfish', 'Blue crab', 'Alimasag', 'kg', ['kg'], 1, C, cold=True,
      subs=['alimango'], aliases=['PSA:Blue crab (Alimasag)']),
    c('talaba', FI, 'shellfish', 'Oyster', 'Talaba', 'kg', ['kg', 'banyera'], 2, C, cold=True,
      aliases=['PSA:Oyster']),
    c('tahong', FI, 'shellfish', 'Green mussel', 'Tahong', 'kg', ['kg', 'banyera'], 2, C, cold=True,
      aliases=['PSA:Mussel']),
    c('pusit', FI, 'shellfish', 'Squid', 'Pusit', 'kg', ['kg'], 1, C, cold=True,
      aliases=['DA:Squid (Pusit Bisaya), Local', 'R6:Squid (Pusit Bisaya), Local', 'PSA:Squid (Pusit)']),

    # ── Dried fish and seaweed ──────────────────────────────────────────────
    c('dried-fish', FI, 'dried_fish', 'Dried fish (tuyo / daing)', 'Tuyo / daing', 'kg', ['kg'], 90, P),
    c('dried-squid', FI, 'dried_fish', 'Dried squid', 'Pusit (tuyo)', 'kg', ['kg'], 90, P),
    c('dried-anchovies', FI, 'dried_fish', 'Dried anchovies', 'Dilis (tuyo)', 'kg', ['kg'], 90, P),
    c('seaweed-guso', FI, 'seaweed', 'Seaweed (guso, fresh)', 'Guso', 'kg', ['kg'], 2, H, cold=True,
      aliases=['PSA:Seaweed']),
    c('seaweed-lato', FI, 'seaweed', 'Sea grapes', 'Lato', 'kg', ['kg'], 2, H, cold=True),

    # ── Live animals (sold live; moving between towns needs vet/shipping papers) ──
    c('hog-live', LI, 'swine', 'Pig, live (for slaughter)', 'Baboy (buhay)', 'head', ['head', 'kg'], 30, L, 'LIVE_ONLY',
      aliases=['PSA:Hog for Slaughter']),
    c('piglet-live', LI, 'swine', 'Piglet, live (for raising)', 'Biik (buhay)', 'head', ['head'], 30, L, 'LIVE_ONLY'),
    c('goat-live', LI, 'ruminants', 'Goat, live', 'Kambing (buhay)', 'head', ['head', 'kg'], 30, L, 'LIVE_ONLY',
      aliases=['PSA:Goat for Slaughter']),
    c('cattle-live', LI, 'ruminants', 'Cattle, live', 'Baka (buhay)', 'head', ['head', 'kg'], 30, L, 'LIVE_ONLY',
      aliases=['PSA:Cattle for Slaughter']),
    c('carabao-live', LI, 'ruminants', 'Carabao, live', 'Kalabaw (buhay)', 'head', ['head', 'kg'], 30, L, 'LIVE_ONLY',
      aliases=['PSA:Carabao for Slaughter']),
    c('native-chicken-live', LI, 'poultry', 'Native chicken, live', 'Native na manok (buhay)', 'head', ['head', 'kg'], 14, L, 'LIVE_ONLY',
      subs=['broiler-live'], aliases=['PSA:Native/Improved Chicken']),
    c('broiler-live', LI, 'poultry', 'Broiler chicken, live', 'Broiler (buhay)', 'head', ['head', 'kg'], 7, L, 'LIVE_ONLY',
      subs=['native-chicken-live'], aliases=['PSA:Broiler Chicken']),
    c('duck-live', LI, 'poultry', 'Duck, live', 'Itik / pato (buhay)', 'head', ['head', 'kg'], 14, L, 'LIVE_ONLY',
      aliases=['PSA:Duck']),

    # ── Eggs ────────────────────────────────────────────────────────────────
    c('egg-chicken', LI, 'eggs', 'Chicken eggs', 'Itlog ng manok', 'tray', ['tray', 'dozen', 'piece'], 21, P,
      aliases=['DA:Chicken Egg (White, Medium)', 'R6:Chicken Egg (White, Medium)', 'PSA:Chicken egg, Layer']),
    c('egg-native-chicken', LI, 'eggs', 'Native chicken eggs', 'Itlog ng native na manok', 'tray', ['tray', 'dozen', 'piece'], 21, P,
      subs=['egg-chicken'], aliases=['PSA:Chicken egg, Native']),
    c('egg-duck', LI, 'eggs', 'Duck eggs', 'Itlog ng itik', 'tray', ['tray', 'dozen', 'piece'], 21, P,
      aliases=['PSA:Duck egg']),

    # ── Meat (only from an NMIS-accredited slaughterhouse) ──────────────────
    c('pork-liempo', LI, 'meat', 'Pork belly (liempo)', 'Liempo', 'kg', ['kg'], 3, P, 'ACCREDITED_ONLY', cold=True,
      aliases=['DA:PORK > Belly (Liempo), Local', 'R6:Pork Belly (Liempo), Local']),
    c('pork-kasim', LI, 'meat', 'Pork shoulder (kasim)', 'Kasim', 'kg', ['kg'], 3, P, 'ACCREDITED_ONLY', cold=True,
      subs=['pork-pigue'], aliases=['DA:PORK > Picnic Shoulder (Kasim), Local', 'R6:Pork Picnic Shoulder (Kasim), Local']),
    c('pork-pigue', LI, 'meat', 'Pork leg (pigue)', 'Pigue', 'kg', ['kg'], 3, P, 'ACCREDITED_ONLY', cold=True,
      subs=['pork-kasim'], aliases=['DA:PORK > Hind Leg (Pigue), Local', 'R6:Pork Hind Leg (Pigue), Local']),
    c('chicken-whole', LI, 'meat', 'Whole chicken, dressed', 'Buong manok (linis)', 'kg', ['kg', 'piece'], 3, P, 'ACCREDITED_ONLY', cold=True,
      aliases=['DA:Whole Chicken, Unbranded', 'R6:Whole Chicken, Local (Unbranded)']),
    c('beef-kenchi', LI, 'meat', 'Beef (fore limb)', 'Karne ng baka', 'kg', ['kg'], 3, P, 'ACCREDITED_ONLY', cold=True,
      aliases=['DA:BEEF > Fore Limb', 'R6:Beef Fore Limb, Local']),
    c('carabeef', LI, 'meat', 'Carabeef', 'Karne ng kalabaw', 'kg', ['kg'], 3, P, 'ACCREDITED_ONLY', cold=True,
      aliases=['DA:BUFFALO > Meat, Local', 'R6:Carabeef Meat, Local']),
    c('goat-meat', LI, 'meat', 'Goat meat', 'Karne ng kambing', 'kg', ['kg'], 3, P, 'ACCREDITED_ONLY', cold=True),
]


# Old seller category name (lower case) -> commodity code, for tagging legacy
# listings. Empty on purpose: every old category (Vegetables, Fruits, Corn,
# Rice & Grains ...) holds several commodities, so none is obvious. Old
# listings are tagged by product name instead (NAME_KEYWORDS).
CATEGORY_NAME_TO_COMMODITY = {}

# Product-name keywords -> commodity code, for tagging old listings. Exact
# word match, case-insensitive. Ambiguous names are left untagged.
NAME_KEYWORDS = {
    'kamatis': 'tomato', 'tomato': 'tomato', 'tomatoes': 'tomato',
    'talong': 'eggplant', 'eggplant': 'eggplant',
    'ampalaya': 'ampalaya',
    'sitaw': 'sitaw', 'sitao': 'sitaw',
    'okra': 'okra',
    'kalabasa': 'squash', 'squash': 'squash',
    'upo': 'upo', 'patola': 'patola', 'sigarilyas': 'sigarilyas',
    'pipino': 'cucumber', 'cucumber': 'cucumber',
    'kangkong': 'kangkong', 'pechay': 'pechay-native', 'petsay': 'pechay-native',
    'mustasa': 'mustasa', 'saluyot': 'saluyot', 'malunggay': 'malunggay', 'alugbati': 'alugbati',
    'repolyo': 'cabbage', 'cabbage': 'cabbage',
    'carrot': 'carrots', 'carrots': 'carrots', 'karot': 'carrots',
    'patatas': 'potato', 'potato': 'potato', 'potatoes': 'potato',
    'sayote': 'chayote', 'chayote': 'chayote',
    'sibuyas': 'onion-red', 'onion': 'onion-red', 'onions': 'onion-red',
    'bawang': 'garlic', 'garlic': 'garlic',
    'luya': 'ginger', 'ginger': 'ginger',
    'kalamansi': 'calamansi', 'calamansi': 'calamansi',
    'kamote': 'camote', 'camote': 'camote',
    'cassava': 'cassava', 'balinghoy': 'cassava', 'gabi': 'gabi', 'ube': 'ube',
    'mangga': 'mango-carabao', 'mango': 'mango-carabao', 'mangoes': 'mango-carabao',
    'saba': 'banana-saba', 'lakatan': 'banana-lakatan', 'latundan': 'banana-latundan',
    'pinya': 'pineapple', 'pineapple': 'pineapple',
    'pakwan': 'watermelon', 'watermelon': 'watermelon',
    'buko': 'coconut-buko', 'niyog': 'coconut-mature',
    'palay': 'palay', 'malagkit': 'rice-glutinous',
    'munggo': 'mungbean', 'monggo': 'mungbean', 'mani': 'peanut',
    'bangus': 'bangus', 'milkfish': 'bangus', 'tilapia': 'tilapia',
    'galunggong': 'galunggong', 'tamban': 'tamban', 'tulingan': 'tulingan',
    'alumahan': 'alumahan', 'tambakol': 'tambakol',
    'sugpo': 'sugpo', 'suahe': 'suahe', 'alimango': 'alimango', 'alimasag': 'alimasag',
    'talaba': 'talaba', 'tahong': 'tahong', 'pusit': 'pusit', 'squid': 'pusit',
}
