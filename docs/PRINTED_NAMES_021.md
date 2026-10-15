# Printed names: provenance and regeneration

Portuguese titles are aliases for an English identity. They do not establish a printing, language or finish of a physical card. The user requested English inventory even for Portuguese cards.

- MTGJSON AtomicCards snapshot 2026-10-15, MIT (notice bundled with the app).
- Compressed source SHA256: `6f5a72943e6dfda97d12988bf071aa2540e8b526b264a98edf3d16c40b38231c`.
- Generated aliases are accepted only when Oracle ID and English name agree with official English-paper Scryfall metadata. Name collisions remain unresolved.
- Two corrections add titles checked on the official Portuguese images because name fields differ. Corrections are data with image URLs/hashes, not card-specific resolver rules.

## Verified image titles
- Acólito de Aclazotz → Acolyte of Aclazotz: [https://api.scryfall.com/cards/a519ec1e-6702-47e1-949d-4b126ff33cbc](https://api.scryfall.com/cards/a519ec1e-6702-47e1-949d-4b126ff33cbc); [official image](https://cards.scryfall.io/normal/front/a/5/a519ec1e-6702-47e1-949d-4b126ff33cbc.jpg?1782808672). Image SHA256 `b9c8e98313c14ae3ec86d990f361e49c41ee7436f091673905f5e81eb8b7ff9c`.
- Lutador Malamet → Malamet Brawler: [https://api.scryfall.com/cards/a6efad36-172b-4a84-aa0b-cd7eafad0790](https://api.scryfall.com/cards/a6efad36-172b-4a84-aa0b-cd7eafad0790); [official image](https://cards.scryfall.io/normal/front/a/6/a6efad36-172b-4a84-aa0b-cd7eafad0790.jpg?1782807945). Image SHA256 `868703a29434c7af8b0731ae2752734b96822c0bfb053a6d2966a49a25a4ed9c`.

## Regenerate

Download AtomicCards.json.xz and its SHA256 from https://mtgjson.com/api/v5/; verify the compressed checksum before use. Keep bulk inputs outside Git. Then:

```sh
python3 tools/build_printed_names.py --atomic /path/AtomicCards.json.xz --scryfall /path/default-cards.jsonl.gz --corrections data/printed_names/verified_corrections.json --output assets/catalogs/printed_names_pt_021.json
```

Sources: https://mtgjson.com/data-models/card/card-atomic/ ; https://mtgjson.com/data-models/foreign-data/ ; https://mtgjson.com/license/ ; https://scryfall.com/docs/api/cards/search

No new images or server deployment are required for this index. New or missing Portuguese titles may require regeneration/review. Unknown or unreadable names still require OCR/review; there is no inferred translation model.
