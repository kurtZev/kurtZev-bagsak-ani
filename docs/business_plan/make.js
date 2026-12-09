const fs = require('fs');
const {
  Document, Packer, Paragraph, TextRun, Table, TableRow, TableCell, WidthType, ShadingType,
  HeadingLevel, AlignmentType, LevelFormat, BorderStyle, Footer, PageNumber, TableOfContents, PageBreak,
} = require('docx');

// ---------------------------------------------------------------- model
const peso = (n, d = 0) => (n < 0 ? '-₱' : '₱') + Math.abs(n).toLocaleString('en-US', { minimumFractionDigits: d, maximumFractionDigits: d });
const A = {
  aov: 1000, online: 0.60, payFee: 0.025, sukiShare: 0.30, rate: 0.05, sukiRate: 0.03,
  pctTax: 0.03, disputes: 3,
  trip: 120, service: 15, riderCut: 0.10, maps: 1.5, claims: 2,
};
const mktRev = A.aov * ((1 - A.sukiShare) * A.rate + A.sukiShare * A.sukiRate);
const mktPay = A.aov * A.online * A.payFee;
const mktTax = mktRev * A.pctTax;
const mktContrib = mktRev - mktPay - mktTax - A.disputes;
const mktContribPass = mktRev - mktTax - A.disputes;
const delTake = A.service + A.trip * A.riderCut;
const delPay = (A.trip + A.service) * A.online * A.payFee;
const delTax = delTake * A.pctTax;
const delContrib = delTake - delPay - A.maps - A.claims - delTax;
const ownTake = A.service;
const ownContrib = ownTake - ownTake * A.online * A.payFee - A.maps - ownTake * A.pctTax;

const mktFixed = [
  ['Operations and customer support staff (1 person, about ₱590/day minimum wage plus SSS, PhilHealth, Pag-IBIG, 13th month)', 20000],
  ['Field onboarding / MAO coordinator (1 person)', 20000],
  ['Marketing: flyers, barangay and market-day visits, Facebook ads', 15000],
  ['Bookkeeper / accountant retainer', 8000],
  ['Cloud: Cloudflare Workers Paid and Containers, Supabase (Pro when the free tier is outgrown), domain', 5000],
  ['Maps and address lookups', 2000],
  ['Permits, insurance and other (monthly average)', 5000],
];
const delFixed = [
  ['Dispatcher / rider operations staff (1 person)', 20000],
  ['Bookkeeper / accountant retainer', 6000],
  ['Rider recruitment, training and safety kit', 5000],
  ['Insurance and permits (monthly average)', 5000],
  ['Marketing to riders and partner shops', 5000],
  ['Cloud (Supabase, Cloudflare Pages) and maps base use', 4000],
];
const sum = (rows) => rows.reduce((s, r) => s + r[1], 0);
const mktFixedTotal = sum(mktFixed);
const delFixedTotal = sum(delFixed);
const be = (fixed, c) => Math.ceil(fixed / c);

// ---------------------------------------------------------------- helpers
const FONT = 'Arial';
const W = 9026; // A4 content width with 1-inch margins
const p = (text, opts = {}) => new Paragraph({ spacing: { after: 120 }, ...opts.para, children: runs(text, opts) });
function runs(text, opts = {}) {
  // **bold** inline
  const parts = String(text).split(/(\*\*[^*]+\*\*)/g).filter(Boolean);
  return parts.map((t) => t.startsWith('**')
    ? new TextRun({ text: t.slice(2, -2), bold: true, font: FONT, size: opts.size || 22 })
    : new TextRun({ text: t, font: FONT, size: opts.size || 22, italics: opts.italics, color: opts.color }));
}
const h1 = (t) => new Paragraph({ heading: HeadingLevel.HEADING_1, children: [new TextRun(t)] });
const h2 = (t) => new Paragraph({ heading: HeadingLevel.HEADING_2, children: [new TextRun(t)] });
const bullet = (t, level = 0) => new Paragraph({ numbering: { reference: 'bul', level }, spacing: { after: 60 }, children: runs(t) });
const num = (t, ref = 'num') => new Paragraph({ numbering: { reference: ref, level: 0 }, spacing: { after: 60 }, children: runs(t) });
const note = (t) => p(t, { italics: true, color: '555555', size: 20 });

const border = { style: BorderStyle.SINGLE, size: 4, color: 'BBBBBB' };
const borders = { top: border, bottom: border, left: border, right: border };
function table(headers, rows, widths, opts = {}) {
  const total = widths.reduce((a, b) => a + b, 0);
  const scale = W / total;
  const cw = widths.map((w) => Math.floor(w * scale));
  cw[cw.length - 1] += W - cw.reduce((a, b) => a + b, 0);
  const cell = (text, i, head, bold) => new TableCell({
    borders, width: { size: cw[i], type: WidthType.DXA },
    shading: head ? { fill: '2E6B3A', type: ShadingType.CLEAR, color: 'auto' } : (bold ? { fill: 'EEF5EF', type: ShadingType.CLEAR, color: 'auto' } : undefined),
    margins: { top: 60, bottom: 60, left: 100, right: 100 },
    children: [new Paragraph({
      alignment: (!head && i > 0 && opts.right && opts.right.includes(i)) ? AlignmentType.RIGHT : AlignmentType.LEFT,
      children: [new TextRun({ text: String(text), font: FONT, size: 19, bold: head || bold, color: head ? 'FFFFFF' : undefined })],
    })],
  });
  return new Table({
    width: { size: W, type: WidthType.DXA }, columnWidths: cw,
    rows: [
      new TableRow({ tableHeader: true, children: headers.map((h, i) => cell(h, i, true)) }),
      ...rows.map((r) => new TableRow({ children: r.cells ? r.cells.map((c, i) => cell(c, i, false, true)) : r.map((c, i) => cell(c, i, false, false)) })),
    ],
  });
}
const bold = (cells) => ({ cells });
const gap = () => new Paragraph({ spacing: { after: 80 }, children: [] });

// ---------------------------------------------------------------- content
const C = [];
C.push(new Paragraph({ heading: HeadingLevel.TITLE, children: [new TextRun('BagsakAni: Money, Profit and Compliance Plan')] }));
C.push(p('Marketplace (BagsakAni) and delivery (BagsakAni Delivery) as two separately owned companies', { italics: true }));
C.push(p('Draft of 9 December 2026. All money figures are estimates to plan with, not promises. Tax and legal points must be confirmed by your accountant and lawyer before launch.', { italics: true, color: '555555', size: 20 }));
C.push(new TableOfContents('Contents', { hyperlink: true, headingStyleRange: '1-2' }));
C.push(new Paragraph({ children: [new PageBreak()] }));

// 1 Summary
C.push(h1('1. Summary'));
C.push(p('BagsakAni is two businesses with two owners that work together on every order:'));
C.push(bullet('**BagsakAni (marketplace)** connects farmers, fisherfolk and livestock raisers with buyers. It earns a commission on each sale: 5%, or 3% for suki (repeat) pairs.'));
C.push(bullet('**BagsakAni Delivery** moves the goods with open riders or helps farmers deliver with their own vehicle. It earns a ₱15 service fee per delivery and 10% of each rider fare.'));
C.push(p('**What it takes to break even** (base case, details in section 7):'));
C.push(table(['Company', 'Earns per order or job after variable costs', 'Fixed costs per month', 'Break-even volume'], [
  ['BagsakAni marketplace (payment fee absorbed, today)', peso(mktContrib, 2), peso(mktFixedTotal), `${be(mktFixedTotal, mktContrib).toLocaleString()} orders/month (about ${Math.ceil(be(mktFixedTotal, mktContrib) / 30)} a day)`],
  ['BagsakAni marketplace (online payment fee paid by the buyer)', peso(mktContribPass, 2), peso(mktFixedTotal), `${be(mktFixedTotal, mktContribPass).toLocaleString()} orders/month (about ${Math.ceil(be(mktFixedTotal, mktContribPass) / 30)} a day)`],
  ['BagsakAni Delivery (rider jobs)', peso(delContrib, 2), peso(delFixedTotal), `${be(delFixedTotal, delContrib).toLocaleString()} jobs/month (about ${Math.ceil(be(delFixedTotal, delContrib) / 30)} a day)`],
], [30, 22, 16, 32]));
C.push(gap());
C.push(p('**The three biggest levers:** (1) who pays the online payment fee, because today it eats about a third of the marketplace commission; (2) order size, because hotel, carinderia and resto buyers order 3 to 5 times more than households; (3) density, because 100 orders a day in 3 to 5 nearby towns is cheaper to serve than the same 100 orders spread across a province.'));

// 2 Where the money goes
C.push(h1('2. Where the money goes'));
C.push(h2('2.1 A normal order: ₱1,000 of vegetables, paid online, delivered by a rider (5 km by motorcycle)'));
C.push(p('The buyer pays one checkout. The marketplace collects it through PayMongo and holds it until delivery. The farmer is paid after the 24-hour complaint window ends.'));
C.push(table(['Step', 'Amount', 'Goes to'], [
  ['Goods', peso(1000), 'Held, then paid to the farmer minus commission'],
  ['Delivery fare (rider trip)', peso(A.trip), 'Collected for BagsakAni Delivery'],
  ['Service fee (BagsakAni Delivery)', peso(A.service), 'Collected for BagsakAni Delivery'],
  bold(['Buyer pays in total', peso(1000 + A.trip + A.service), '']),
], [45, 20, 35], { right: [1] }));
C.push(gap());
C.push(table(['Who', 'Receives', 'How it is worked out'], [
  ['Farmer', peso(950), '₱1,000 minus 5% commission'],
  ['BagsakAni marketplace', peso(50), '5% commission on the goods (plus any referral fee, section 4)'],
  ['Rider', peso(A.trip - A.trip * A.riderCut), `Fare ₱${A.trip} minus 10% (fuel, waiting and helper fees, if any, also go to the rider)`],
  ['BagsakAni Delivery', peso(delTake), `₱${A.service} service fee + ₱${A.trip * A.riderCut} (10% of the fare)`],
  ['PayMongo (payment fee, about 2.5% with VAT)', peso((1000 + A.trip + A.service) * A.payFee, 2), 'Each company pays the share on its own money (section 2.6)'],
], [28, 14, 58], { right: [1] }));
C.push(note('Rider check: ₱108 minus about ₱12 of fuel = about ₱96 for a 25 to 35 minute trip, roughly ₱190 an hour. The Western Visayas minimum wage is about ₱590 a day, or ₱74 an hour.'));

C.push(h2('2.2 Farmer delivers with own vehicle, buyer pays cash'));
C.push(bullet('Buyer pays the farmer ₱1,000 for the goods plus the farmer\'s own delivery charge, in cash.'));
C.push(bullet('The farmer\'s 5% (₱50) becomes a debit on the farmer\'s BagsakAni ledger. It is taken from the farmer\'s next online payout, or the farmer settles it.'));
C.push(bullet('BagsakAni Delivery earns its ₱15 service fee (tracking, photos at pickup and hand-over, proof for disputes) plus an own-vehicle percentage that starts at 0%.'));
C.push(bullet('Cash orders have limits per buyer trust level (₱500 for new buyers by default), so new accounts cannot make large cash orders.'));

C.push(h2('2.3 Suki order (the buyer has completed 3 orders with this farm)'));
C.push(p('Same ₱1,000 order: the farmer pays 3% (₱30) instead of 5% (₱50) and keeps ₱970. The marketplace earns ₱20 less on this order. Section 3 explains why this is worth it.'));

C.push(h2('2.4 Sold by weight (fish, meat, produce by the kilo, live animals)'));
C.push(p('Example: 10 kg tilapia at ₱150/kg = ₱1,500 paid and held. The farmer weighs at packing and records 9.4 kg with a photo of the scale.'));
C.push(bullet('Final price: 9.4 × ₱150 = ₱1,410. The ₱90 difference goes back to the buyer automatically.'));
C.push(bullet('Commission is worked out on ₱1,410 (₱70.50 at 5%).'));
C.push(bullet('If the weight is higher, the buyer approves the extra in the app (up to 10% by default). The buyer is never charged more without saying yes.'));

C.push(h2('2.5 Reservations and pre-orders'));
C.push(bullet('**Hold:** the buyer pays a 20% deposit (at least ₱20) to hold goods. A buyer who does not show up loses 20% to the farmer as a no-show fee.'));
C.push(bullet('**Pre-order before harvest:** 20% deposit, with the rest paid when the goods are ready. The price is fixed at the time of the reservation.'));
C.push(bullet('Commission applies to the final sale, not to the deposit.'));

C.push(h2('2.6 Who pays the payment fee'));
C.push(p('PayMongo charges about 2.2% for GCash and 2.0% for Maya, plus VAT (about 2.5% in total), and more for cards. With two owners, each company should pay the fee on its own share:'));
C.push(bullet('**Marketplace:** pays the fee on the goods money. Today this costs about ₱15 on a ₱1,000 order (if 60% of orders are paid online), which is a third of its ₱44 average commission.'));
C.push(bullet('**Delivery:** the marketplace deducts 2.5% of the delivery money it collected before remitting it (the partner_processing_percent setting).'));
C.push(bullet('**Recommendation:** show a small "online payment fee" to the buyer, or raise the commission on online orders. Either one roughly halves the marketplace break-even (section 7).'));

C.push(h2('2.7 Pabili: the rider buys for the customer (BagsakAni Delivery only)'));
C.push(p('For shops and market stalls that are not on the marketplace. The buyer prepays everything before the rider leaves, so the rider never uses their own money. Example: a ₱1,000 shopping limit, ₱800 actually spent, ₱120 fare:'));
C.push(table(['Line', 'Buyer prepays', 'Goes to'], [
  ['Shopping limit', peso(1000), '₱800 back to the rider for what was bought (receipt photo), ₱200 refunded to the buyer'],
  ['Delivery fare', peso(120), 'Rider ₱108, BagsakAni Delivery ₱12'],
  ['Pabili fee', peso(25), 'All to the rider (for the shopping time)'],
  ['Service fee (BagsakAni Delivery)', peso(15), 'BagsakAni Delivery'],
  ['Payment handling (2.5% of the shopping limit)', peso(25), 'BagsakAni Delivery, to pay the payment provider; not refunded'],
  bold(['Total prepaid', peso(1185), '']),
], [34, 18, 48], { right: [1] }));
C.push(note('Why the payment handling line matters: the payment provider charges about 2.5% on all money paid in, including the shopping money, and usually keeps its fee when part of it is refunded. Without this line, a ₱1,000 pabili would cost BagsakAni Delivery about ₱29 in fees against a ₱27 take, a loss on every job. With it, a pabili job earns about the same as a normal job (₱27 take), minus a slightly higher claims risk. Pabili does not change the marketplace profit.'));

// 3 Suki
C.push(h1('3. How suki works'));
C.push(num('A buyer becomes suki of a farm after **3 completed orders** with that farm (completed = received and not fully refunded).', 'n1'));
C.push(num('From the next order on, the farmer pays **3%** instead of 5% on that buyer\'s orders.', 'n1'));
C.push(num('The rate is fixed on each order line when the order is made. Older orders keep their rate.', 'n1'));
C.push(num('Both sides see it: buyers see "You are a suki of this farm" and their progress ("1 more order to become suki"); farmers see "Suki order · fee 3%".', 'n1'));
C.push(num('Both numbers (3 orders, 3%) can be changed in Admin. Setting the order count to 0 turns suki off.', 'n1'));
C.push(p('**Why give up ₱20 per order?** Research on online marketplaces shows that the pairs who trust each other most are the ones most likely to start dealing directly and stop paying the platform (Gu & Zhu, 2021). A suki pair that stays earns the marketplace ₱30 per order; a suki pair that leaves earns ₱0. The lower fee, plus held payment, delivery photos, sales records and ratings, gives repeat pairs a reason to stay.'));

// 4 Referral
C.push(h1('4. How the referral fee works'));
C.push(p('The marketplace brings BagsakAni Delivery its customers: the marketplace books the job, collects the buyer\'s money and handles the buyer\'s questions. The referral fee is what Delivery pays the marketplace for that, per **delivered** job.'));
C.push(table(['Part', 'What it is', 'Default'], [
  ['Fixed amount', 'Pesos per delivered job booked through the marketplace', '₱0'],
  ['Percentage', 'A percentage of Delivery\'s own take on that job (service fee + its cut), not of the whole fare', '0%'],
  ['Cap', 'Never more than Delivery\'s take on the job', 'Always on'],
  ['Failed or cancelled jobs', 'No referral fee', 'Always on'],
], [22, 58, 20]));
C.push(gap());
C.push(p(`**Example** if the two owners agree ₱3 + 10%: Delivery's take on the 5 km job is ₱${delTake}, so the referral fee is ₱3 + ₱${(delTake * 0.1).toFixed(2)} = ₱${(3 + delTake * 0.1).toFixed(2)}. Delivery keeps ₱${(delTake - 3 - delTake * 0.1).toFixed(2)}; the marketplace earns ₱${(3 + delTake * 0.1).toFixed(2)} on top of its commission.`));
C.push(p('**Recommendation:** keep it at ₱0 for the first 6 months while Delivery recruits riders and reaches its break-even, then agree a small fixed amount (₱3 to ₱5). Put the number, the review date and the settlement period in the partner agreement (section 9.1).'));
C.push(h2('4.1 Weekly settlement between the two companies'));
C.push(p('Both admin areas will show the same settlement report, which they must agree with each other:'));
C.push(table(['Line', 'Example week (500 rider jobs)'], [
  ['Delivery fares + service fees collected by the marketplace', peso(500 * (A.trip + A.service))],
  ['minus referral fees earned by the marketplace (at ₱0 default)', peso(0)],
  ['minus Delivery\'s share of payment fees (2.5% of online-paid delivery money, 60% online)', peso(-500 * (A.trip + A.service) * A.online * A.payFee)],
  bold(['Marketplace remits to BagsakAni Delivery', peso(500 * (A.trip + A.service) * (1 - A.online * A.payFee))]),
  ['Cash jobs: cash held by riders, listed per rider and per job', 'settled separately, daily'],
], [70, 30], { right: [1] }));
C.push(note('Delivery then pays its riders their earnings from the remitted money. Mark each settled week with the bank or GCash reference number in both admin areas.'));

// 5 Revenue streams
C.push(h1('5. Revenue streams'));
C.push(h2('5.1 BagsakAni marketplace'));
C.push(table(['Stream', 'Status', 'Notes'], [
  ['Sale commission 5% (3% suki)', 'Built', 'Main income. Farmer pays; shown in pesos.'],
  ['Referral fee from Delivery', 'Being built (setting)', 'Per delivered job, by agreement.'],
  ['Online payment fee to buyer', 'Recommended', 'Covers PayMongo; halves break-even.'],
  ['Pro tools for bigger sellers', 'Built, switched off', 'Scheduled sales and similar tools. Keep off until there are many sellers.'],
  ['Hotel, carinderia, resto supply contracts', 'Later', 'Bigger orders, regular schedule, invoice billing.'],
  ['Featured listings / promoted stores', 'Later', 'Only once buyers are many; never hide the DA price check.'],
], [32, 20, 48]));
C.push(h2('5.2 BagsakAni Delivery'));
C.push(table(['Stream', 'Status', 'Notes'], [
  ['Service fee ₱15 per delivery (rider or own vehicle)', 'Being built (migration 33)', 'All to BagsakAni Delivery.'],
  ['10% of rider fare (at least ₱15 total take per job)', 'Built (10%); minimum being built', 'Fuel, waiting and helper fees stay with the rider.'],
  ['Own-vehicle percentage', 'Being built (setting, 0%)', 'Optional percentage on the farmer\'s own delivery charge.'],
  ['Delivery for other shops through the partner connection', 'Later', 'Same app, more jobs per rider = better rider income.'],
  ['Multi-stop runs', 'Built', 'Several orders in one trip: lower cost per job, same fees.'],
], [36, 26, 38]));

// 6 Costs
C.push(h1('6. Costs'));
C.push(h2('6.1 Costs per order or job (variable)'));
C.push(table(['Marketplace, per ₱1,000 order', 'Amount', 'Assumption'], [
  ['Average commission', peso(mktRev, 2), '70% normal at 5%, 30% suki at 3%'],
  ['Payment fee on goods', peso(-mktPay, 2), '60% of orders paid online, about 2.5% fee'],
  ['Percentage tax', peso(-mktTax, 2), '3% of the commission (non-VAT, under ₱3M a year)'],
  ['Refund and dispute losses', peso(-A.disputes, 2), 'Reserve per order'],
  bold(['Earns per order', peso(mktContrib, 2), '']),
], [40, 18, 42], { right: [1] }));
C.push(gap());
C.push(table(['Delivery, per 5 km rider job', 'Amount', 'Assumption'], [
  ['Service fee + 10% of fare', peso(delTake, 2), `₱${A.service} + 10% of ₱${A.trip}`],
  ['Payment fee share', peso(-delPay, 2), '2.5% of online-paid delivery money (60% online)'],
  ['Maps and route lookups', peso(-A.maps, 2), 'Estimate'],
  ['Claims / damaged-goods reserve', peso(-A.claims, 2), 'Estimate; delivery photos reduce false claims'],
  ['Percentage tax', peso(-delTax, 2), '3% of Delivery\'s take (if Delivery is an agent of the riders, section 10)'],
  bold(['Earns per rider job', peso(delContrib, 2), '']),
  ['Own-vehicle job (service fee only)', peso(ownContrib, 2), '₱15 minus payment share, maps, tax'],
], [40, 18, 42], { right: [1] }));
C.push(h2('6.2 Fixed costs per month (lean team, owners not yet paid)'));
C.push(table(['BagsakAni marketplace', 'Per month'], [...mktFixed.map(([a, b]) => [a, peso(b)]), bold(['Total', peso(mktFixedTotal)])], [80, 20], { right: [1] }));
C.push(gap());
C.push(table(['BagsakAni Delivery', 'Per month'], [...delFixed.map(([a, b]) => [a, peso(b)]), bold(['Total', peso(delFixedTotal)])], [80, 20], { right: [1] }));
C.push(note('Cloud costs in US dollars are converted at about ₱58 per dollar. Owners\' own salaries are not included; add them once the business can carry them.'));
C.push(h2('6.3 One-time start-up costs (estimates)'));
C.push(table(['Item', 'Estimate'], [
  ['SEC registration (corporation or One Person Corporation), BIR registration, books of accounts, Mayor\'s permit, barangay clearance (each company)', '₱20,000 to ₱40,000'],
  ['Lawyer: partner agreement, data sharing agreement, Terms and Privacy review', '₱30,000 to ₱80,000'],
  ['Google Play developer account (one time) and Apple developer account (yearly)', 'About ₱1,500 and ₱5,800 a year'],
  ['Launch marketing in the first towns (tarpaulins, flyers, market-day booths)', '₱20,000 to ₱50,000'],
  ['Rider starter kits (cold boxes, vests) if Delivery supplies them', '₱1,500 to ₱3,000 per rider'],
], [72, 28]));

// 7 Break-even
C.push(h1('7. What to reach to be profitable'));
const levels = [20, 50, 100, 150, 200];
C.push(h2('7.1 Marketplace profit per month by orders per day'));
C.push(table(['Orders a day', 'Orders a month', 'Goods sold (GMV)', 'Profit: payment fee absorbed', 'Profit: buyer pays payment fee'],
  levels.map((d) => [String(d), (d * 30).toLocaleString(), peso(d * 30 * A.aov), peso(d * 30 * mktContrib - mktFixedTotal), peso(d * 30 * mktContribPass - mktFixedTotal)]),
  [14, 16, 22, 24, 24], { right: [1, 2, 3, 4] }));
C.push(h2('7.2 Delivery profit per month by rider jobs per day'));
const dl = [20, 50, 75, 100, 150];
C.push(table(['Rider jobs a day', 'Jobs a month', 'Riders needed (about 10 jobs each a day)', 'Profit per month'],
  dl.map((d) => [String(d), (d * 30).toLocaleString(), String(Math.ceil(d / 10)), peso(d * 30 * delContrib - delFixedTotal)]),
  [20, 20, 34, 26], { right: [1, 2, 3] }));
C.push(note('Profit here is before 20% corporate income tax (CREATE Act rate for small corporations) and before paying the owners.'));
C.push(h2('7.3 Targets'));
C.push(table(['Stage', 'Orders a day', 'What it takes', 'Rough timing'], [
  ['Pilot', '10 to 20', '1 to 2 towns, 50 farmers, 200 buyers, 3 riders; fix what breaks', 'Months 1 to 3'],
  ['Traction', '50', '3 to 5 towns in one district, 200 active farmers, 600 buyers, first 5 carinderia/hotel buyers', 'Months 4 to 8'],
  ['Break-even (both)', '65 to 100', 'About 380 farmers getting 8 orders a month each, 1,000 buyers ordering 3 times a month, 8 riders', 'Months 9 to 15'],
  ['Profit', '150+', 'Second district, B2B contracts, buyer payment fee on, referral fee agreed', 'Year 2'],
], [16, 14, 52, 18]));
C.push(h2('7.4 How to get there faster'));
C.push(num('**Turn on a buyer payment fee or a higher online commission.** It cuts the marketplace break-even from about 100 to about 63 orders a day.', 'n2'));
C.push(num('**Sell to businesses.** One carinderia buying ₱5,000 twice a week is worth about 40 household orders a month.', 'n2'));
C.push(num('**Stay dense.** Open towns next to each other, so riders do more jobs per hour and multi-stop runs fill up.', 'n2'));
C.push(num('**Work through the MAO.** Farmers trust their Municipal Agriculture Office, and the research shows paid field staff onboard farmers better than volunteers.', 'n2'));
C.push(num('**Keep pairs on the app.** Suki pricing, held payment, delivery photos, sales records for loans, and hidden phone numbers until the first paid order.', 'n2'));
C.push(num('**Watch the weekly numbers:** orders a day, share paid online, repeat buyers, leakage report, rider jobs per hour, refunds.', 'n2'));

C.push(h2('7.5 Lean scenario (with profit levers switched on)'));
C.push(p('With a lean fixed cost base (about ₱35,000/month for BagsakAni marketplace and about ₱25,000/month for BagsakAni Delivery) and the approved profit levers turned on — ₱10 buyer platform fee, ₱15 minimum commission per order, 6% commission / 4% suki, barangay pickup points (₱5/parcel) with grouped delivery runs, pay-per-result onboarding agents (₱50 first sale + 1% for 3 months), featured store boosts, and farm inputs on riders\' return trips:'));
C.push(table(['Company', 'Lean fixed cost / month', 'Estimated break-even', 'Key drivers'], [
  ['BagsakAni (marketplace)', 'About ₱35,000', 'About 21 orders a day (~630/month)', '₱10 buyer platform fee + ₱15 min commission + 6%/4% rates + boosts'],
  ['BagsakAni Delivery', 'About ₱25,000', 'About 50 drops a day (~1,500/month)', '₱15 service fee + 10% cut + grouped runs + return-trip farm inputs'],
], [24, 22, 24, 30]));

// 8 Operations
C.push(h1('8. Operations'));
C.push(h2('8.1 BagsakAni marketplace'));
C.push(table(['How often', 'Task'], [
  ['Daily', 'Approve new sellers (RSBSA/FishR check or MAO confirmation); answer complaints within the 24-hour window; check refunds and failed payments; look at price alerts (sudden jumps, prices over the legal maximum).'],
  ['Daily', 'Check that DA prices loaded; enter any SRP or price freeze the DA or LGU declares (Admin, Price ceilings).'],
  ['Weekly', 'Farmer payouts; settlement with BagsakAni Delivery; leakage and contact-sharing reports; review paused sellers.'],
  ['Monthly', 'Seller statements; MAO summaries and recognition; check that Terms and seller agreement match the settings.'],
  ['Monthly / quarterly', 'BIR returns and withholding summaries (when withholding is on); give sellers their BIR 2307.'],
], [18, 82]));
C.push(h2('8.2 BagsakAni Delivery'));
C.push(table(['How often', 'Task'], [
  ['Daily', 'Approve riders (licence, OR/CR, police or NBI clearance, vehicle photo); watch open jobs; collect cash held by riders from cash orders; handle damage claims using the pickup and hand-over photos.'],
  ['Weekly', 'Update the pump price in Admin (PH prices change every Tuesday); rider payouts; settlement with the marketplace.'],
  ['Monthly', 'Delivery money summary; rider safety refresher; review areas and fares per town.'],
  ['When opening a new town', 'Set the area, fares, maximum trip distance (15 km default), and recruit at least 3 riders first.'],
], [18, 82]));

// 9 Compliance
C.push(h1('9. Compliance and legal'));
C.push(note('This is a checklist for your lawyer and accountant, not legal advice. Rules change; confirm each item before launch.'));
C.push(h2('9.1 Between the two companies'));
C.push(bullet('**Partner agreement:** referral fee and review date, settlement period and method, who answers buyer complaints, liability for lost or damaged goods (photos as evidence), service levels, ending the agreement.'));
C.push(bullet('**Data sharing agreement:** buyer names, phone numbers and addresses go from the marketplace to Delivery. The Data Privacy Act requires a written agreement and a stated purpose.'));
C.push(bullet('**Collection on behalf:** the marketplace collects delivery money for Delivery. The agreement should say this is not marketplace income, so it is not taxed twice.'));
C.push(h2('9.2 Both companies'));
C.push(bullet('**Business registration:** SEC (or DTI for a sole owner), BIR Certificate of Registration (Form 2303), books of accounts, Mayor\'s permit, barangay clearance; SSS, PhilHealth and Pag-IBIG as employer.'));
C.push(bullet('**Invoices:** under the Ease of Paying Taxes Act, sales invoices replace official receipts. Each company invoices its own fees.'));
C.push(bullet('**Data Privacy Act (RA 10173):** appoint a Data Protection Officer; register with the National Privacy Commission (the app stores government IDs such as RSBSA and valid IDs, which count as sensitive personal information); breach procedure; Privacy Policy (published at /privacy).'));
C.push(bullet('**Internet Transactions Act (RA 11967):** sellers are mainly liable to buyers, and the platform is liable when it is negligent. A complaint process is required (built: 24-hour complaint window, photos, refunds).'));
C.push(h2('9.3 Marketplace'));
C.push(bullet('**Price Act (RA 7581):** never allow prices above an SRP or a price freeze (built; being extended to every price type).'));
C.push(bullet('**Holding buyer money:** holding payments until delivery may look like a regulated payment activity under the National Payment Systems Act (RA 11127). Keep the money inside PayMongo\'s own features or a bank arrangement, and ask a lawyer to confirm the setup does not need BSP registration.'));
C.push(bullet('**Seller checks:** RSBSA (farmers) or FishR (fisherfolk) verification through the MAO (built); BIR Form 2303 from sellers above the exemption (being built).'));
C.push(bullet('**Livestock:** moving live hogs between provinces needs a veterinary health certificate, a BAI local shipping permit, and in ASF areas negative test results; some provinces ban entry. Limit live-animal deliveries to the same province until the documents feature exists.'));
C.push(bullet('**Meat and fish:** meat should come from an NMIS-accredited slaughterhouse; check BFAR and LGU rules for fish transport. Fresh produce from the farmer\'s own farm is the simplest category to start with.'));
C.push(h2('9.4 Delivery'));
C.push(bullet('**Riders:** decide and write down whether riders are independent contractors or employees (DOLE rules on delivery riders apply either way: safety, fair pay, no unfair deactivation).'));
C.push(bullet('**Insurance:** personal accident insurance for riders, and goods-in-transit cover or a clear claims limit in the Terms.'));
C.push(bullet('**Vehicles:** valid licence and OR/CR are required in the app. Confirm with LTFRB/LTO that goods delivery by motorcycle needs no franchise in your towns.'));

// 10 Taxes
C.push(h1('10. Taxes'));
C.push(table(['Tax', 'Marketplace', 'Delivery'], [
  ['Business tax', '3% percentage tax on gross receipts while under ₱3M a year; 12% VAT above that', 'Same'],
  ['What counts as gross receipts', 'Commission (and referral fees), if the marketplace is an agent of the seller', 'Only service fee + cut if Delivery is an agent of the riders. If Delivery sells the trip itself, the whole fare counts and VAT comes much sooner. Decide this with the accountant.'],
  ['Income tax', '20% on net taxable income for small corporations (25% above the limits)', 'Same'],
  ['Withholding on sellers (RR 16-2023)', '1% of half of gross payouts to sellers (0.5% overall), unless the seller files a sworn declaration of ₱500,000 or less a year. Being built, switched off until the accountant confirms.', 'Ask the accountant whether payouts to riders are covered.'],
  ['Withholding on staff and suppliers', 'Payroll tax; expanded withholding on some supplier payments', 'Same'],
  ['Local business tax', 'Per LGU, on gross receipts', 'Same'],
], [20, 40, 40]));

// 11 Settings
C.push(h1('11. Money settings in Admin'));
C.push(p('Every number in this plan is a setting, so the owners can change it without a new app version.'));
C.push(table(['Setting', 'Default', 'Company', 'Status'], [
  ['Seller commission', '5%', 'Marketplace', 'Live in code'],
  ['Suki: completed orders needed / suki rate', '3 orders / 3%', 'Marketplace', 'Built, to deploy'],
  ['Pre-order and hold deposit', '20% (hold at least ₱20)', 'Marketplace', 'Live in code'],
  ['No-show fee', '20%', 'Marketplace', 'Live in code'],
  ['Complaint window before the farmer is paid', '24 hours', 'Marketplace', 'Live in code'],
  ['Warning when price is above the DA price by', '20%', 'Marketplace', 'Live in code'],
  ['Weight tolerance (buyer approves extra up to)', '10%', 'Marketplace', 'Being built'],
  ['Referral fee from Delivery (fixed / %)', '₱0 / 0%', 'Both', 'Being built'],
  ['BIR withholding on seller payouts', 'Off', 'Marketplace', 'Being built'],
  ['Rider fare cut', '10%', 'Delivery', 'Live'],
  ['Service fee (rider and own vehicle)', '₱15', 'Delivery', 'Being built (migration 33)'],
  ['Minimum take per rider job', '₱15', 'Delivery', 'Being built'],
  ['Own-vehicle percentage', '0%', 'Delivery', 'Being built'],
  ['Partner payment-fee share', '2.5%', 'Delivery', 'Being built'],
  ['Pabili: spending limit / rider fee / payment handling', '₱1,000 / ₱25 / 2.5%', 'Delivery', 'Being built'],
  ['Pump price for the fuel adjustment', '₱60/L (update weekly)', 'Delivery', 'Live'],
  ['Goods photos required at pickup and hand-over', 'On', 'Delivery', 'Live'],
], [40, 22, 16, 22]));

// 12 Assumptions & sources
C.push(h1('12. Assumptions and sources'));
C.push(p('**Assumptions used in the numbers:** average household order ₱1,000; 60% of orders paid online; 30% of orders are suki; PayMongo about 2.5% including VAT; 5 km motorcycle trip fare ₱120; about 10 rider jobs per rider per day; ₱58 per US dollar. Change these as real data comes in. The weekly reports in Admin will show the real values.'));
C.push(p('**Sources:**'));
[
  'Gu & Zhu (2021), Trust and Disintermediation, Management Science: https://pubsonline.informs.org/doi/10.1287/mnsc.2020.3583',
  'Gu, Technology and Disintermediation in Online Marketplaces: https://mackinstitute.wharton.upenn.edu/wp-content/uploads/2021/03/Gu-Grace_Technology-and-Disintermediation-in-Online-Marketplaces.pdf',
  'J-PAL / IPA, mobile marketplace evaluation in Uganda: https://povertyactionlab.org/print/pdf/node/1888',
  'PayMongo pricing: https://paymongo.com/pricing',
  'Grab Philippines rider commission: https://www.grab.com/ph/blog/driver/netearningsupdate/',
  'Lalamove vehicle rates: https://www.lalamove.com/en-ph/all-vehicle-pricing-detail',
  'Western Visayas wage order 2026 (PNA): https://www.pna.gov.ph/article/dole-approves-wage-increases-in-w-visayas-soccsksargen',
  'BIR RR 16-2023 (PwC summary): https://pwc.com/ph/en/tax/tax-publications/taxwise-or-otherwise/2024/when-the-bir-says-mine-to-online-sellers.html',
  'Internet Transactions Act summary (Forvis Mazars): https://www.forvismazars.com/ph/en/insights/corporate-secretarial-alerts/internet-transactions-act-of-2023',
  'BSP Operators of Payment Systems: https://www.bsp.gov.ph/SitePages/PaymentsAndSettlements/PaymentsAndSettlements.aspx',
  'DA circular on ASF and hog movement (AC 06, s2024): https://da.gov.ph/wp-content/uploads/2024/08/ac06_s2024.pdf',
].forEach((s) => C.push(bullet(s)));

const doc = new Document({
  creator: 'SmartPath Tech', title: 'BagsakAni Money, Profit and Compliance Plan',
  styles: {
    default: { document: { run: { font: FONT, size: 22 } } },
    paragraphStyles: [
      { id: 'Title', name: 'Title', basedOn: 'Normal', run: { font: FONT, size: 40, bold: true, color: '2E6B3A' }, paragraph: { spacing: { before: 0, after: 120 }, keepNext: true } },
      { id: 'Heading1', name: 'Heading 1', basedOn: 'Normal', next: 'Normal', quickFormat: true, run: { font: FONT, size: 30, bold: true, color: '2E6B3A' }, paragraph: { spacing: { before: 320, after: 120 }, keepNext: true, outlineLevel: 0 } },
      { id: 'Heading2', name: 'Heading 2', basedOn: 'Normal', next: 'Normal', quickFormat: true, run: { font: FONT, size: 24, bold: true }, paragraph: { spacing: { before: 220, after: 100 }, keepNext: true, outlineLevel: 1 } },
    ],
  },
  numbering: {
    config: [
      { reference: 'bul', levels: [{ level: 0, format: LevelFormat.BULLET, text: '•', alignment: AlignmentType.LEFT, style: { paragraph: { indent: { left: 540, hanging: 270 } } } }] },
      ...['num', 'n1', 'n2'].map((r) => ({ reference: r, levels: [{ level: 0, format: LevelFormat.DECIMAL, text: '%1.', alignment: AlignmentType.LEFT, style: { paragraph: { indent: { left: 540, hanging: 320 } } } }] })),
    ],
  },
  features: { updateFields: true },
  sections: [{
    properties: { page: { size: { width: 11906, height: 16838 }, margin: { top: 1440, bottom: 1440, left: 1440, right: 1440 } } },
    footers: { default: new Footer({ children: [new Paragraph({ alignment: AlignmentType.CENTER, children: [new TextRun({ text: 'BagsakAni plan · draft 9 Dec 2026 · page ', font: FONT, size: 16, color: '777777' }), new TextRun({ children: [PageNumber.CURRENT], font: FONT, size: 16, color: '777777' })] })] }) },
    children: C,
  }],
});

Packer.toBuffer(doc).then((buf) => {
  fs.writeFileSync(process.argv[2], buf);
  console.log('ok', JSON.stringify({ mktRev, mktPay, mktContrib, mktContribPass, delTake, delContrib, ownContrib, mktFixedTotal, delFixedTotal, beM: be(mktFixedTotal, mktContrib), beMP: be(mktFixedTotal, mktContribPass), beD: be(delFixedTotal, delContrib) }));
});
