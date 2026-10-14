"""Valida o SQL real do projeto com SQLite, sem dependências adicionais."""
from pathlib import Path
import re
import sqlite3
import tempfile

source = (Path(__file__).resolve().parents[1] / 'lib/data/collection_schema.dart').read_text()
sql = dict(re.findall(r"static const (\w+) = '''(.*?)''';", source, re.S))

def add(db, sid='m11-print', lang='en', finish='nonfoil', condition='unspecified', qty=1, date=100, image=None):
    with db:
        changed = db.execute(sql['increment'], [qty, 'Lightning Bolt', 'Magic 2011', 'm11', '149', image, sid, lang, finish, condition]).rowcount
        if not changed:
            db.execute(sql['insert'], [sid, 'Lightning Bolt', 'Magic 2011', 'm11', '149', lang, int(finish != 'nonfoil'), finish, qty, condition, image, date])

with tempfile.TemporaryDirectory() as folder:
    filename = str(Path(folder) / 'collection.db')
    db = sqlite3.connect(filename)
    db.execute(sql['createTable'])
    # Simula migração de banco v1 para v2 sem remover a coleção.
    db.execute(sql['createCache'])
    db.execute("INSERT OR REPLACE INTO api_cache VALUES (?, ?, ?)", ('query', '{"id":"a"}', 100))
    db.execute("INSERT OR REPLACE INTO api_cache VALUES (?, ?, ?)", ('query', '{"id":"b"}', 200))
    assert db.execute('SELECT body, expires_at FROM api_cache WHERE key = ?', ('query',)).fetchone() == ('{"id":"b"}', 200)
    db.commit()
    add(db, qty=3, image='local.jpg')
    add(db, qty=1, date=200)
    assert db.execute('SELECT quantity, date_added, image_uri FROM collection').fetchone() == (4, 100, 'local.jpg')
    for kwargs in [dict(sid='clb-print'), dict(lang='pt'), dict(finish='foil'), dict(finish='etched'), dict(condition='lp')]:
        add(db, **kwargs)
    assert db.execute('SELECT COUNT(*), SUM(quantity) FROM collection').fetchone() == (6, 9)
    for qty in [0, -1]:
        try:
            add(db, sid='invalid', qty=qty)
        except sqlite3.IntegrityError:
            pass
        else:
            raise AssertionError('Quantidade inválida aceita')
    try:
        db.execute(sql['insert'], ['m11-print', 'Bolt', 'M11', 'm11', '149', 'en', 0, 'nonfoil', 1, 'unspecified', None, 300])
    except sqlite3.IntegrityError:
        db.rollback()
    else:
        raise AssertionError('Duplicata aceita')
    db.execute('UPDATE collection SET quantity = 2 WHERE id = 1')
    db.commit()
    db.close()
    db = sqlite3.connect(filename)
    assert db.execute('SELECT quantity FROM collection WHERE id = 1').fetchone() == (2,)
    assert db.execute('SELECT expires_at FROM api_cache WHERE key = ?', ('query',)).fetchone() == (200,)
    with db:
        db.execute('DELETE FROM collection WHERE id = 1')
    assert db.execute('SELECT COUNT(*) FROM collection').fetchone() == (5,)
    db.close()
print('SQL validado: mesclagem, separação de variantes, data/imagem, restrições, persistência, remoção e cache após migração.')

# Migração v2 -> v3 em coleção já preenchida.
migration = sqlite3.connect(':memory:')
migration.execute(sql['createTable'].replace('  card_json TEXT,\n', '').replace('  price_date INTEGER,\n', ''))
migration.execute("INSERT INTO collection (scryfall_id,name,set_name,set_code,collector_number,language,foil,finish,quantity,condition,date_added) VALUES ('a','Bolt','M11','m11','149','en',0,'nonfoil',4,'nm',100)")
for field in ['addMetadata', 'addPriceDate']:
    migration.execute(re.search(r"static const " + field + r" = '(.*?)';", source)[1])
migration.execute('UPDATE collection SET card_json = ? WHERE id=1', ('{"rarity":"common","colors":["R"]}',))
assert migration.execute('SELECT quantity, date_added, card_json FROM collection').fetchone() == (4, 100, '{"rarity":"common","colors":["R"]}')
migration.close()
print('Migração v2 -> v3 preserva quantidade/data e aceita metadados.')
