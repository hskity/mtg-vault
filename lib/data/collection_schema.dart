abstract final class CollectionSchema {
  static const version = 8;
  static const createCollections =
      'CREATE TABLE collections (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL COLLATE NOCASE UNIQUE CHECK(length(trim(name)) > 0))';
  static const defaultCollection =
      "INSERT INTO collections (id, name) VALUES (1, 'Minha coleção')";
  static const createDrafts =
      'CREATE TABLE scan_drafts (id TEXT PRIMARY KEY, body TEXT NOT NULL, photo BLOB)';
  static const addMetadata = 'ALTER TABLE collection ADD COLUMN card_json TEXT';
  static const addPriceDate =
      'ALTER TABLE collection ADD COLUMN price_date INTEGER';
  static const addDeckCardLanguage =
      "ALTER TABLE deck_cards ADD COLUMN language TEXT NOT NULL DEFAULT 'en'";
  static const addDeckCardFinish =
      "ALTER TABLE deck_cards ADD COLUMN finish TEXT NOT NULL DEFAULT 'nonfoil'";

  static const createCache = '''
CREATE TABLE api_cache (
  key TEXT PRIMARY KEY,
  body TEXT NOT NULL,
  expires_at INTEGER NOT NULL
)
''';

  static const createTable = '''
CREATE TABLE collection (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  collection_id INTEGER NOT NULL DEFAULT 1 REFERENCES collections(id),
  scryfall_id TEXT NOT NULL CHECK(length(scryfall_id) > 0),
  name TEXT NOT NULL,
  set_name TEXT NOT NULL,
  set_code TEXT NOT NULL,
  collector_number TEXT NOT NULL,
  language TEXT NOT NULL,
  foil INTEGER NOT NULL CHECK(foil IN (0, 1)),
  finish TEXT NOT NULL CHECK(finish IN ('nonfoil', 'foil', 'etched')),
  quantity INTEGER NOT NULL CHECK(quantity > 0),
  condition TEXT NOT NULL DEFAULT 'unspecified'
    CHECK(condition IN ('unspecified', 'nm', 'lp', 'mp', 'hp', 'dmg')),
  image_uri TEXT,
  date_added INTEGER NOT NULL,
  card_json TEXT,
  price_date INTEGER,
  CHECK((finish = 'nonfoil' AND foil = 0) OR
        (finish IN ('foil', 'etched') AND foil = 1)),
  UNIQUE(collection_id, scryfall_id, language, finish, condition)
)
''';

  static const insert = '''
INSERT INTO collection (
  collection_id, scryfall_id, name, set_name, set_code, collector_number,
  language, foil, finish, quantity, condition, image_uri, date_added
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
''';

  // UPDATE + INSERT na mesma transação funciona também no SQLite do Android 7.
  static const increment = '''
UPDATE collection SET quantity = quantity + ?, name = ?, set_name = ?,
  set_code = ?, collector_number = ?, image_uri = COALESCE(?, image_uri)
WHERE collection_id = ? AND scryfall_id = ? AND language = ? AND finish = ? AND condition = ?
''';

  static const createDecks = '''
CREATE TABLE decks (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL CHECK(length(trim(name)) > 0),
  format TEXT NOT NULL DEFAULT 'commander',
  description TEXT NOT NULL DEFAULT '',
  tags TEXT NOT NULL DEFAULT '[]',
  custom_categories TEXT NOT NULL DEFAULT '[]',
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
)
''';

  static const createDeckCards = '''
CREATE TABLE deck_cards (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  deck_id INTEGER NOT NULL REFERENCES decks(id) ON DELETE CASCADE,
  scryfall_id TEXT NOT NULL CHECK(length(scryfall_id) > 0),
  name TEXT NOT NULL,
  set_code TEXT NOT NULL DEFAULT '',
  collector_number TEXT NOT NULL DEFAULT '',
  language TEXT NOT NULL DEFAULT 'en',
  finish TEXT NOT NULL DEFAULT 'nonfoil',
  zone TEXT NOT NULL DEFAULT 'mainboard'
    CHECK(zone IN ('commander', 'mainboard', 'sideboard', 'maybeboard')),
  quantity INTEGER NOT NULL CHECK(quantity > 0),
  primary_category TEXT NOT NULL DEFAULT 'Outros',
  categories TEXT NOT NULL DEFAULT '[]',
  color_tag TEXT NOT NULL DEFAULT 'none',
  image_uri TEXT,
  card_json TEXT,
  note TEXT NOT NULL DEFAULT '',
  UNIQUE(deck_id, scryfall_id, zone)
)
''';

  static const createDeckRevisions = '''
CREATE TABLE deck_revisions (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  deck_id INTEGER REFERENCES decks(id) ON DELETE SET NULL,
  deck_name TEXT NOT NULL,
  format TEXT NOT NULL DEFAULT 'commander',
  deck_hash TEXT NOT NULL,
  cards_text TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  UNIQUE(deck_id, deck_hash)
)
''';

  static const createMatches = '''
CREATE TABLE matches (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  deck_id INTEGER REFERENCES decks(id) ON DELETE SET NULL,
  revision_id INTEGER REFERENCES deck_revisions(id) ON DELETE SET NULL,
  played_at INTEGER NOT NULL,
  duration_seconds INTEGER NOT NULL DEFAULT 0,
  winner_name TEXT NOT NULL DEFAULT '',
  win_type TEXT NOT NULL DEFAULT 'combat',
  player_count INTEGER NOT NULL DEFAULT 4,
  participants TEXT NOT NULL DEFAULT '[]',
  notes TEXT NOT NULL DEFAULT '',
  updated_at INTEGER NOT NULL
)
''';
}
