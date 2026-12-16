// Read by modules/features/gateway/overview.nix: Valet's `wallos-costs`, Wallos's recurring costs per month and per year.

// payments per month by Wallos's cycle (1 daily, 2 weekly, 3 monthly), as its statistics count them
const PER_MONTH = { 1: 30, 2: 4.35, 3: 1 };
const YEARLY = 4;

// active subscriptions only, with `user` only that Wallos user's; a one-time payment (cycle 5) is no recurring cost
const totals = (d, o) => {
  let month = 0;
  let year = 0;
  for (const s of d.subs?.subscriptions ?? []) {
    if (s.inactive || (o.user && Number(s.user_id) !== o.user)) continue;
    const cycle = Number(s.cycle);
    const price = (Number(s.price) || 0) / Math.max(1, Number(s.frequency) || 1);
    if (PER_MONTH[cycle]) month += price * PER_MONTH[cycle];
    else if (cycle === YEARLY) year += price;
  }
  return { month, year };
};

// in the key's user's main currency; other currencies count converted only once that user has exchange rates
const money = (d) => {
  const c = (d.currencies?.currencies ?? []).find((c) => Number(c.id) === Number(d.currencies?.main_currency)) ?? {};
  try {
    const f = new Intl.NumberFormat("en", { style: "currency", currency: c.code });
    return (n) => f.format(n);
  } catch {
    return (n) => `${c.symbol ?? ""}${n.toFixed(2)}`;
  }
};

const check = (d) => {
  // a bad key is still a 200
  for (const a of [d.subs, d.currencies]) if (a?.success === false) throw new Error(`Wallos said: ${a.title}`);
};

export default ({ z, service }) =>
  service({
    type: "wallos-costs",
    name: "Wallos",
    icon: "coins",
    logo: "wallos",
    auth: { query: "api_key" },
    options: { user: z.number().int().positive().optional() },
    every: "15m",
    // with a user, every user's subscriptions, which Wallos answers only to user 1's key
    get: (o) => ({
      subs: `/api/subscriptions/get_subscriptions.php?convert_currency=true${o.user ? "&all-user-subscription=1" : ""}`,
      currencies: "/api/currencies/get_currencies.php",
    }),
    stats: (d, o) => {
      check(d);
      const { month, year } = totals(d, o);
      const $ = money(d);
      return [
        { label: "Monthly", value: $(month) },
        { label: "Annual", value: $(year) },
        { label: "Adjusted monthly", value: $(month + year / 12) },
        { label: "Adjusted annual", value: $(month * 12 + year) },
      ];
    },
    headline: (d, o) => {
      const { month, year } = totals(d, o);
      return { value: money(d)(month + year / 12), sub: "Adjusted monthly" };
    },
    sample: {
      subs: {
        success: true,
        title: "subscriptions",
        subscriptions: [
          { id: 1, name: "Streaming", price: 10, currency_id: 1, cycle: 3, frequency: 1, inactive: 0, user_id: 2 },
          { id: 2, name: "Quarterly", price: 30, currency_id: 1, cycle: 3, frequency: 3, inactive: 0, user_id: 2 },
          { id: 3, name: "Weekly", price: 2, currency_id: 1, cycle: 2, frequency: 1, inactive: 0, user_id: 2 },
          { id: 4, name: "Domain", price: 120, currency_id: 1, cycle: 4, frequency: 1, inactive: 0, user_id: 2 },
          { id: 5, name: "Insurance", price: 240, currency_id: 1, cycle: 4, frequency: 2, inactive: 0, user_id: 2 },
          { id: 6, name: "Licence", price: 50, currency_id: 1, cycle: 5, frequency: 1, inactive: 0, user_id: 2 },
          { id: 7, name: "Cancelled", price: 99, currency_id: 1, cycle: 3, frequency: 1, inactive: 1, user_id: 2 },
          { id: 8, name: "Theirs", price: 15, currency_id: 1, cycle: 3, frequency: 1, inactive: 0, user_id: 1 },
          { id: 9, name: "Their yearly", price: 60, currency_id: 1, cycle: 4, frequency: 1, inactive: 0, user_id: 1 },
        ],
        notes: [],
      },
      currencies: {
        success: true,
        title: "currencies",
        main_currency: 1,
        currencies: [
          { id: 1, name: "Euro", symbol: "€", code: "EUR", rate: "1.0000", in_use: true },
          { id: 2, name: "US Dollar", symbol: "$", code: "USD", rate: "1.1000", in_use: false },
        ],
        notes: [],
      },
    },
    sampleOptions: { user: 2 },
    expect: {
      Monthly: "€28.70",
      Annual: "€240.00",
      "Adjusted monthly": "€48.70",
      "Adjusted annual": "€584.40",
    },
  });
