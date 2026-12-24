#!/usr/bin/env python3
"""Construit backend/data/pilot/nancy-events.json depuis l'extraction DATAtourisme (events-jsonld.json).

Usage : python3 -I build_events.py <events-jsonld.json> <sortie.json> [AAAA-MM-JJ]

Règles : aucun champ inventé. Ce que DATAtourisme ne publie pas reste null :
 - pas de lien de réservation (hasBookingContact absent des fiches du Grand Nancy) → bookingUrl null ;
 - pas d'information d'accessibilité (reducedMobilityAccess absent) → accessibilité null ;
 - tarifs repris tels que publiés (schema:offers / priceSpecification), sinon null.
"""
import json, sys, datetime
from zoneinfo import ZoneInfo

TZ = ZoneInfo('Europe/Paris')
TYPE_FR = [
    ('Concert', 'Concert'), ('schema:MusicEvent', 'Musique'), ('schema:TheaterEvent', 'Théâtre'), ('ShowEvent', 'Spectacle'),
    ('schema:Festival', 'Festival'), ('schema:ExhibitionEvent', 'Exposition'), ('ScreeningEvent', 'Projection'),
    ('Conference', 'Conférence'), ('ChildrensEvent', 'Jeune public'), ('Market', 'Marché'), ('SaleEvent', 'Vente'),
    ('Visit', 'Visite'), ('Practice', 'Atelier'), ('Reading', 'Lecture'), ('LocalAnimation', 'Animation'),
    ('FairOrShow', 'Salon'), ('SocialEvent', 'Soirée'), ('GarageSale', 'Brocante'),
]

def val(x):
    if isinstance(x, dict):
        return x.get('@value')
    if isinstance(x, list):
        return val(x[0]) if x else None
    return x

def as_list(x):
    return x if isinstance(x, list) else ([x] if x is not None else [])

def dt(date, time):
    d = datetime.date.fromisoformat(date)
    if time:
        h, m, *_ = (int(p) for p in time.split(':'))
        return datetime.datetime(d.year, d.month, d.day, h, m, tzinfo=TZ)
    return datetime.datetime(d.year, d.month, d.day, tzinfo=TZ)

def main(src, out, today=None):
    today = datetime.date.fromisoformat(today) if today else datetime.date.today()
    items = json.load(open(src, encoding='utf-8'))
    events, skipped_past = [], 0
    for it in items:
        types = [fr for key, fr in TYPE_FR if key in it.get('@type', [])]
        types = list(dict.fromkeys(types))
        loc = it.get('isLocatedAt') or {}
        loc = loc[0] if isinstance(loc, list) else loc
        addr = loc.get('schema:address') or {}
        addr = addr[0] if isinstance(addr, list) else addr
        streets = [s for s in as_list(addr.get('schema:streetAddress')) if s]
        city = addr.get('schema:addressLocality') or val((addr.get('hasAddressCity') or {}).get('rdfs:label'))
        geo = loc.get('schema:geo') or {}
        lat, lon = val(geo.get('schema:latitude')), val(geo.get('schema:longitude'))
        contact = as_list(it.get('hasContact'))
        email = next((c.get('schema:email') for c in contact if c.get('schema:email')), None)
        phone = next((c.get('schema:telephone') for c in contact if c.get('schema:telephone')), None)
        web = next((c.get('foaf:homepage') for c in contact if c.get('foaf:homepage')), None)
        email, phone, web = (val(email) if email else None), (val(phone) if phone else None), (val(web) if web else None)
        prices = []
        for o in as_list(it.get('schema:offers')):
            for ps in as_list(o.get('schema:priceSpecification')):
                p = val(ps.get('schema:price'))
                if p is None:
                    continue
                label = val((ps.get('hasEligiblePolicy') or {}).get('rdfs:label'))
                aud = val((ps.get('hasAudience') or {}).get('rdfs:label'))
                extra = ', '.join(x for x in (aud, label) if x)
                prices.append(f"{p.replace('.', ',')} {ps.get('schema:priceCurrency', '')}".strip() + (f' ({extra})' if extra else ''))
        desc_obj = it.get('owl:topObjectProperty') or {}
        description = val(desc_obj.get('shortDescription')) or val(it.get('rdfs:comment'))
        venue = next((s for s in streets if not any(ch.isdigit() for ch in s)), None)
        periods = as_list(it.get('takesPlaceAt'))
        fr = {'Monday': 'lundi', 'Tuesday': 'mardi', 'Wednesday': 'mercredi', 'Thursday': 'jeudi', 'Friday': 'vendredi', 'Saturday': 'samedi', 'Sunday': 'dimanche'}
        base = {
            'sourceUrl': it['@id'], 'title': val(it.get('rdfs:label')), 'types': types, 'performers': [],
            'venueName': venue, 'street': ', '.join(streets) or None, 'postalCode': addr.get('schema:postalCode'), 'city': city,
            'lat': float(lat) if lat else None, 'lon': float(lon) if lon else None,
            'email': email, 'phone': phone, 'website': web, 'bookingUrl': None,
            'priceText': ' ; '.join(prices) or None, 'accessibilityText': None, 'accessibilityLabels': [],
            'sourceUpdatedAt': val(it.get('lastUpdate')),
        }
        single, multi = [], []
        for per in periods:
            sd, ed = val(per.get('startDate')), val(per.get('endDate')) or val(per.get('startDate'))
            if not sd:
                continue
            if datetime.date.fromisoformat(ed) < today:
                skipped_past += 1
                continue
            (multi if sd != ed else single).append((sd, ed, val(per.get('startTime')), val(per.get('endTime')), per))
        n = 0
        for sd, ed, st, et, per in sorted(single, key=lambda x: (x[0], x[2] or '')):
            if n >= 12:
                break
            events.append({**base, 'sourceId': f"{it['@id']}#{sd}{'T' + st if st else ''}",
                           'description': (description or '')[:2000] or None,
                           'startDate': dt(sd, st).isoformat(), 'endDate': dt(ed, et).isoformat() if et else None,
                           'allDay': not st})
            n += 1
        if multi:
            # Périodes longues (expositions, marchés…) : une seule fiche, horaires publiés listés tels quels.
            sd = min(m[0] for m in multi)
            ed = max(m[1] for m in multi)
            lines = []
            for msd, med, st, et, per in sorted(multi):
                days = [fr.get(str(d.get('@id', '')).replace('schema:', ''), '') for d in as_list(per.get('appliesOnDay'))]
                if st:
                    lines.append(f"du {msd[8:10]}/{msd[5:7]} au {med[8:10]}/{med[5:7]} : {st[:5]}" + (f"–{et[:5]}" if et else '') + (f" ({', '.join(d for d in days if d)})" if any(days) else ''))
            hours = ('Horaires publiés : ' + ' ; '.join(dict.fromkeys(lines)) + '.') if lines else None
            events.append({**base, 'sourceId': f"{it['@id']}#{sd}/{ed}",
                           'description': ((hours + '\n\n') if hours else '') + (description or '')[:2000] or None,
                           'startDate': dt(sd, None).isoformat(),
                           'endDate': (dt(ed, None) + datetime.timedelta(hours=23, minutes=59)).isoformat(),
                           'allDay': True})
    meta = {'source': 'datatourisme', 'license': 'Licence Ouverte / Etalab 2.0',
            'url': 'https://www.data.gouv.fr/api/1/datasets/r/b3ff8ed5-06f1-429e-a452-d2dabc52cdb4',
            'fetchedAt': today.isoformat(), 'zone': 'Grand Nancy (48.60–48.76 N, 6.05–6.32 E)',
            'counts': {'sourceItems': len(items), 'occurrences': len(events), 'pastPeriodsSkipped': skipped_past,
                       'withPrice': sum(1 for e in events if e['priceText']), 'withBookingUrl': 0, 'withAccessibility': 0,
                       'withPhone': sum(1 for e in events if e['phone']), 'withWebsite': sum(1 for e in events if e['website'])}}
    json.dump({'meta': meta, 'events': events}, open(out, 'w', encoding='utf-8'), ensure_ascii=False, indent=1)
    print(json.dumps(meta['counts']))

if __name__ == '__main__':
    main(*sys.argv[1:4])
