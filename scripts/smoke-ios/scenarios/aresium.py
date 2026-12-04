"""Check the start screen, a category change, the layouts and the lock using invented payments."""
from decimal import Decimal
import re

# The server sample cannot save. The isolated phone sample imports invented CSVs.
# Rename through the existing sample driver: engine category names are not catalog
# keys, whereas these invented user category names stay verbatim in both languages.
SOURCE = 'Smoke groceries'
TARGET = 'Smoke target'
ARGS = ('-samplePhone', '-sampleRenameCategory', 'groceries',
        '-categoryName', SOURCE, '-sampleOwn', TARGET)


def cents(text, language):
    value = re.findall(r'[−-]?\d[\d.,]*', text)[-1].replace('−', '-')
    value = value.replace('.', '').replace(',', '.') if language == 'de' else value.replace(',', '')
    return abs(int(Decimal(value) * 100))


def run(r):
    # The fresh simulator has no saved layout, so this is Numbers, which everybody starts with.
    pick_month(r)
    r.tap(id='overview')
    source = r.wait_for(SOURCE, literal=True, contains=True, type='Button')[0]
    before_label = source['AXLabel']
    before = cents(before_label, r.language)
    r.screenshot('before')
    amount = open_payment(r)
    change_category(r, before_label, before, amount)
    r.tap(id='chevron.left', type='Button')
    r.expect(id='monthNumber')
    switch_layout(r)
    check_lock_and_forget(r)


def signed_result(label):
    """The whole euros a month's row and the number above end with, as spoken: "October, result plus €1,513" and
    "Oktober 2026, Ergebnis, plus 1.513 €" are both 1513, with minus −1513; "€0" has no sign."""
    sign, amount = re.search(r'(plus|minus)?\s*€?([\d.,]+)\s*€?$', label).groups()
    return int(re.sub(r'[.,]', '', amount)) * (-1 if sign == 'minus' else 1)


def is_shown(row, above):
    """Whether the number above is this row's month: it is headed "October 2026", or as the row while the month runs."""
    name, year = row['AXLabel'].split(', ')[0], row['AXUniqueId'].removeprefix('month-')[:4]
    return above.split(', ')[0] in (name, f'{name} {year}')


def pick_month(r):
    before = r.wait_for(id='monthNumber')[0]['AXLabel']
    months = [e for e in r.visible() if (e.get('AXUniqueId') or '').startswith('month-')]
    # In a month's first week that is the month before, not the newest row.
    shown = [e for e in months if is_shown(e, before)]
    r.require(len(shown) == 1 and len(months) > 1, f'The month above is one of several rows: {before!r}')
    r.require(signed_result(before) == signed_result(shown[0]['AXLabel']),
              f'The month above has its row\'s result: {before!r}, its row {shown[0]["AXLabel"]!r}')
    picked = next(e for e in months if e is not shown[0])
    r.tap(id=picked['AXUniqueId'])
    r.expect(before, literal=True, present=False)
    after = r.wait_for(id='monthNumber')[0]['AXLabel']
    r.require(is_shown(picked, after) and signed_result(after) == signed_result(picked['AXLabel']),
              f'The month picked stands above with its result: {after!r}, its row {picked["AXLabel"]!r}')
    r.screenshot('month-picked')


def switch_layout(r):
    """Numbers to Categories through Settings and the chooser. It stays for the launches after this."""
    r.tap(id='gearshape', type='Button')
    r.wait_for('Done', type='Button', table='Shared')
    r.scroll_to(id='layout')
    r.tap(id='layout')
    # What the cards say tells which is in the middle: AXe also lists what VoiceOver doesn't reach, so the button for the
    # layout in use and the start screens in the cards are there all the time.
    in_use = r.catalog.label('In use')
    r.wait_for(id='layoutCards', value=in_use)
    r.swipe(start=(300, 400), end=(100, 400))
    r.expect(id='layoutCards', value=in_use, present=False)
    r.screenshot('chooser-categories')
    r.tap(id='useLayout')
    r.expect(id='layoutCards', present=False)
    r.expect(id='three-expenses')
    r.expect(id='monthNumber', present=False)
    r.expect('Done', type='Button', table='Shared', present=False)
    r.screenshot('categories')


def open_payment(r):
    r.tap(SOURCE, literal=True, contains=True, type='Button')
    r.wait_for('Monthly spend')
    # Dates are formatted data, not UI catalog keys. Use the first observed month
    # from this sample category; do not duplicate English/German month names.
    months = [e['AXLabel'] for e in r.visible() if e.get('type') == 'Button'
              and re.search(r'\b20\d\d\b', e.get('AXLabel') or '') and '€' in e['AXLabel']]
    r.require(bool(months), 'Sample category shows a month row with a total')
    month = months[0]
    r.tap(month, literal=True, type='Button')
    r.wait_for(id='selectPayments')
    payments = [e['AXLabel'] for e in r.visible() if e.get('type') == 'Button'
                and 'REWE Markt GmbH' in (e.get('AXLabel') or '')]
    r.require(bool(payments), 'Sample month shows a fictional REWE payment')
    payment = payments[0]
    amount = cents(payment, r.language)
    r.tap(payment, literal=True, type='Button')
    r.wait_for(id='changeCategory')
    return amount


def change_category(r, before_label, before, amount):
    r.tap(id='changeCategory')
    r.wait_for(id='saveCategory')
    r.tap(TARGET, literal=True, type='Button')
    r.expect(TARGET, literal=True, type='Button', child_id='checkmark')
    r.tap(id='saveCategory')
    r.wait_for('Only this one', type='Button')
    r.tap('Only this one', type='Button')
    r.expect(id='saveCategory', present=False)
    chip = r.wait_for(id='categoryChip')[0]
    r.require(chip['AXLabel'] == TARGET, f'Payment category is {TARGET!r}; observed {chip["AXLabel"]!r}')
    r.screenshot('payment-moved')
    r.tap('Done', type='Button', table='Shared')
    r.expect(id='changeCategory', present=False)
    r.tap(id='chevron.left', type='Button')
    r.expect(id='selectPayments', present=False)
    r.tap(id='chevron.left', type='Button')
    r.expect('Monthly spend', present=False)
    r.expect(before_label, literal=True, type='Button', present=False)
    source = r.wait_for(SOURCE, literal=True, contains=True, type='Button')[0]
    after = cents(source['AXLabel'], r.language)
    # Overview totals round to euros; the two rounded endpoints can differ by €1.
    r.require(before > after and abs((before - after) - amount) <= 100,
              f'Source total falls by the payment: before={before}c, after={after}c, payment={amount}c (rounding ≤100c)')
    r.screenshot('overview-after')


def digit_count(r, count):
    key = '%lld of %lld digits'
    template = r.catalog.label(key)
    return template.replace('%1$lld', str(count)).replace('%2$lld', '6').replace('%lld', str(count), 1).replace('%lld', '6')


def lock(r):
    # The app locks after more than 10 s away; on a busy Mac a wait of 12 was as short as 10.8 for the app.
    r.background_and_return(20)
    r.wait_for('Enter your code')
    allowed = {'Aresium', digit_count(r, 0), *map(str, range(10))}
    allowed.update(r.catalog.label(label, table='Localizable')
                   for label in ('Enter your code', 'Delete', 'Forgot the code?'))
    tree = r.accessibility_elements()
    labels = {node['AXLabel'] for node in tree if node.get('AXLabel')}
    extra = labels - allowed
    r.require(not extra, f'Only lock labels are exposed, got {sorted(extra)}')
    r.require(not any(node.get('AXValue') for node in tree),
              'No accessibility values are exposed behind the lock')
    buttons = {node.get('AXLabel') for node in r.visible() if node.get('type') == 'Button'}
    r.require(set(map(str, range(10))) <= buttons, 'Every lock digit is reachable')


def unlock(r):
    for count, digit in enumerate('123456', start=1):
        r.tap(digit, literal=True, type='Button')
        if count < 6:
            r.expect(digit_count(r, count), literal=True)
        else:
            r.expect('Enter your code', present=False)


def forget(r, name):
    r.screenshot(f'locked-{name}')
    r.tap('Forgot the code?', type='Button')
    r.wait_for('Delete Aresium data', type='Button')
    r.tap('Delete Aresium data', type='Button')
    r.wait_for('No data yet')
    r.expect('Start tour', type='Button')
    r.expect('Enter your code', present=False)
    r.expect('Add cash', present=False)
    r.expect('Skip', type='Button', present=False)
    r.expect(id='changeCategory', present=False)
    r.require(not any('€' in (node.get('AXLabel') or '') for node in r.accessibility_elements()),
              'The empty start screen exposes no payment amounts')
    r.screenshot(f'forgot-{name}')


def check_lock_and_forget(r):
    # Seed the sample's code. Backgrounding, entering the code and deleting run
    # through the real AppLock, keypad and ContentView on the simulator.
    args = ARGS + ('-sampleOverview', '-sampleLock', 'code', '-sampleUnlocked')
    r.relaunch(args)
    r.expect(id='three-expenses')
    open_payment(r)
    lock(r)
    unlock(r)
    r.wait_for(id='changeCategory')
    lock(r)
    forget(r, 'payment')

    r.relaunch(args)
    r.tap('Import', type='PopUpButton')
    r.wait_for('Add cash', type='Button')
    r.tap('Add cash', type='Button')
    r.wait_for('Add cash', type='Heading')
    lock(r)
    forget(r, 'cash')

    r.relaunch(args + ('-sampleQuickSort', '-sampleQuickSortOffer'))
    r.tap('Go through', type='Button')
    r.wait_for('Skip', type='Button')
    lock(r)
    forget(r, 'quick-sort')
