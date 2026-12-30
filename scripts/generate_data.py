"""Generate synthetic raw data for Company A, a placeholder professional association.

Every account carries a hidden engagement level that drifts year to year. It drives
event attendance, portal logins, email clicks, volunteer roles and, through them,
whether the account renews. Organizations also engage before they join, and a larger
pool of prospects engages without ever joining. Nothing here comes from a real organization.

Run: python scripts/generate_data.py  (writes parquet files to data/raw/)
"""

from datetime import date, datetime, timedelta
from pathlib import Path

import numpy as np
import pandas as pd

SEED = 20261228
FIRST_CYCLE = 2010          # first membership cycle simulated (July 1, 2010)
ACTIVITY_START = date(2016, 7, 1)  # portal, email and event tracking begin
AS_OF = date(2026, 12, 28)  # data runs up to this day
OUT = Path(__file__).resolve().parents[1] / "data" / "raw"

rng = np.random.default_rng(SEED)
# prospects draw from their own stream, so adding them leaves the member simulation unchanged
rng_p = np.random.default_rng(SEED + 1)
N_PROSPECTS = 1500

REGIONS = ["Americas", "Europe", "Asia Pacific", "Middle East and Africa"]


def sigmoid(x):
    return 1 / (1 + np.exp(-x))


def ts(d, hour=None):
    hour = rng.integers(7, 20) if hour is None else hour
    return datetime(d.year, d.month, d.day, int(hour), int(rng.integers(0, 60)))


def month_starts(start, end):
    d = date(start.year, start.month, 1)
    while d <= end:
        yield d
        d = date(d.year + (d.month == 12), d.month % 12 + 1, 1)


# accounts -------------------------------------------------------------------

def make_accounts():
    rows, n_initial = [], 1150
    joins = [(FIRST_CYCLE - int(rng.integers(0, 25))) for _ in range(n_initial)]
    for year in range(FIRST_CYCLE + 1, AS_OF.year + 1):
        joins += [year] * int(rng.integers(55, 80))
    for i, join_year in enumerate(joins):
        member_type = "academic" if rng.random() < 0.3 else "firm"
        tier = "standard" if member_type == "academic" else rng.choice(
            ["standard", "small_firm", "nonprofit"], p=[0.6, 0.25, 0.15])
        size = int(np.clip(rng.lognormal(1.3, 0.6), 1, 25))
        rows.append(dict(
            account_id=f"A{i + 1:05d}",
            account_name=f"Organization {i + 1:04d}",
            member_type=member_type,
            dues_tier=tier,
            region=rng.choice(REGIONS, p=[0.45, 0.25, 0.2, 0.1]),
            join_year=join_year,
            size=size,
            engagement=rng.normal(0, 1),
        ))
    return pd.DataFrame(rows)


def make_contacts(accounts):
    rows, cid = [], 0
    for a in accounts.itertuples():
        for k in range(a.size):
            cid += 1
            created = date(max(a.join_year, 2005), int(rng.integers(1, 13)), int(rng.integers(1, 28)))
            rows.append(dict(
                contact_id=f"C{cid:06d}", account_id=a.account_id,
                first_name="Contact", last_name=f"{cid:06d}",
                job_title=rng.choice(["Director", "Manager", "Principal", "Analyst", "Professor",
                                      "Program Lead", "Vice President", "Coordinator"]),
                created_at=ts(created), is_deleted=bool(rng.random() < 0.01),
            ))
    return pd.DataFrame(rows)


# membership simulation --------------------------------------------------------

def simulate(accounts, contacts):
    memberships, rep_history, roles, regs, logins, emails = [], [], [], [], [], []
    events = make_events()
    contacts_by_account = contacts.groupby("account_id")["contact_id"].apply(list).to_dict()
    mid = 0

    for a in accounts.itertuples():
        people = contacts_by_account[a.account_id]
        z = a.engagement
        start_year = max(a.join_year, FIRST_CYCLE)
        active, tenure, ever, rep = False, start_year - a.join_year, False, people[0]
        rep_history.append(dict(account_id=a.account_id, contact_id=rep,
                                valid_from=ts(date(start_year, 7, 1))))

        for year in range(start_year, AS_OF.year + 1):
            cycle_start = date(year, 7, 1)
            if cycle_start > AS_OF:
                break
            z = 0.75 * z + rng.normal(0, 0.55)
            year_signal = dict(attended=0, programs=0, logins=0, clicks=0, leader=False,
                               committee=False, rep_changed=False,
                               tracked=cycle_start >= ACTIVITY_START)

            if active or not ever:
                # renewal decision for this cycle, from last year's behavior
                if ever and not last_signal["tracked"]:
                    # before tracking began, behavior isn't recorded, so lapse follows engagement alone
                    logit = (-2.3 - 1.1 * z + 0.6 * last_late + 0.5 * (tenure < 2)
                             - (0.4 if a.member_type == "academic" else 0))
                    lapses = rng.random() < sigmoid(logit)
                elif ever:
                    s = last_signal
                    logit = (-1.1 - 0.9 * z - 0.35 * np.log1p(s["attended"])
                             - 0.25 * np.log1p(s["programs"]) - 0.45 * (s["logins"] > 0)
                             - 0.3 * (s["clicks"] > 0) - 0.5 * s["leader"] - 0.3 * s["committee"]
                             + 0.55 * s["rep_changed"] + 0.6 * last_late
                             + 0.5 * (tenure < 2) + 0.2 * (2 <= tenure < 5)
                             + (0.35 if a.dues_tier == "small_firm" else 0)
                             + (0.25 if a.dues_tier == "nonprofit" else 0)
                             - (0.4 if a.member_type == "academic" else 0))
                    lapses = rng.random() < sigmoid(logit)
                else:
                    lapses = False
            else:
                # a lapsed account sometimes rejoins
                if rng.random() < sigmoid(-3.2 + 0.6 * z):
                    lapses, active = False, False
                else:
                    continue

            mid += 1
            if lapses:
                memberships.append(dict(
                    membership_id=f"M{mid:07d}", account_id=a.account_id,
                    plan_name=f"{a.member_type.title()} Membership",
                    cycle_start_date=cycle_start, cycle_end_date=date(year + 1, 6, 30),
                    invoice_status="cancelled", amount_due=dues(a),
                    paid_at=None, cancelled_at=ts(cycle_start + timedelta(days=int(rng.integers(20, 200)))),
                    created_at=ts(cycle_start - timedelta(days=int(rng.integers(30, 70)))),
                ))
                active, tenure = False, 0
                continue

            late = rng.random() < sigmoid(-1.6 - 0.7 * z)
            paid = cycle_start + timedelta(days=int(rng.integers(30, 150) if late else -rng.integers(1, 60)))
            if paid > AS_OF:
                paid = None
            memberships.append(dict(
                membership_id=f"M{mid:07d}", account_id=a.account_id,
                plan_name=f"{a.member_type.title()} Membership",
                cycle_start_date=cycle_start, cycle_end_date=date(year + 1, 6, 30),
                invoice_status="paid" if paid else "open", amount_due=dues(a),
                paid_at=ts(paid) if paid else None, cancelled_at=None,
                created_at=ts(cycle_start - timedelta(days=int(rng.integers(30, 70)))),
            ))
            # data quirks: a migration leftover that expires before it starts, and plan switches
            if rng.random() < 0.006:
                mid += 1
                memberships.append(dict(
                    membership_id=f"M{mid:07d}", account_id=a.account_id,
                    plan_name=f"{a.member_type.title()} Membership",
                    cycle_start_date=cycle_start, cycle_end_date=cycle_start - timedelta(days=1),
                    invoice_status="paid", amount_due=0.0, paid_at=None, cancelled_at=None,
                    created_at=datetime(2019, 3, 2, 4, 0),
                ))
            active, ever, tenure, last_late = True, True, tenure + 1, late

            # one year of behavior inside this cycle
            cycle_end = min(date(year + 1, 6, 30), AS_OF)
            if rng.random() < sigmoid(-2.4 - 0.5 * z) and len(people) > 1:
                rep = rng.choice([p for p in people if p != rep])
                year_signal["rep_changed"] = True
                rep_history.append(dict(account_id=a.account_id, contact_id=rep,
                                        valid_from=ts(cycle_start + timedelta(days=int(rng.integers(10, 300))))))
            if rng.random() < sigmoid(-2.6 + 0.9 * z):
                who = rng.choice(people)
                year_signal["leader"] = True
                roles.append(dict(contact_id=who, role_type="board", role_name="Council Member",
                                  start_date=cycle_start, end_date=date(year + 1, 6, 30)))
            if rng.random() < sigmoid(-1.4 + 0.8 * z):
                who = rng.choice(people)
                year_signal["committee"] = True
                roles.append(dict(contact_id=who, role_type="committee",
                                  role_name=rng.choice(["Standards Committee", "Events Committee",
                                                        "Research Committee", "Awards Committee"]),
                                  start_date=cycle_start, end_date=date(year + 1, 6, 30)))

            if cycle_end >= ACTIVITY_START:
                for p in people:
                    pz = z + rng.normal(0, 0.6)
                    for e in events:
                        if not (cycle_start <= e["start_date"] <= cycle_end):
                            continue
                        base = -2.6 if e["event_type"] == "conference" else -4.3
                        if rng.random() < sigmoid(base + 0.9 * pz):
                            regs.append(dict(contact_id=p, event_id=e["event_id"],
                                             registered_at=ts(e["start_date"] - timedelta(days=int(rng.integers(5, 90)))),
                                             registration_status="cancelled" if rng.random() < 0.06 else "confirmed"))
                            if e["event_type"] == "conference":
                                year_signal["attended"] += 1
                            else:
                                year_signal["programs"] += 1
                    for m in month_starts(max(cycle_start, ACTIVITY_START), cycle_end):
                        for _ in range(rng.poisson(max(0.0, 0.25 * np.exp(0.8 * pz)))):
                            day = m + timedelta(days=int(rng.integers(0, 28)))
                            if day <= AS_OF:
                                logins.append(dict(contact_id=p, logged_in_at=ts(day)))
                                year_signal["logins"] += 1
                        if rng.random() < sigmoid(-0.4 + 0.5 * pz):
                            day = m + timedelta(days=int(rng.integers(1, 10)))
                            if day <= AS_OF:
                                emails.append(dict(contact_id=p, campaign_id=f"NL{m:%Y%m}",
                                                   event_type="open", occurred_at=ts(day)))
                                if rng.random() < sigmoid(-1.9 + 0.6 * pz):
                                    emails.append(dict(contact_id=p, campaign_id=f"NL{m:%Y%m}",
                                                       event_type="click", occurred_at=ts(day, 21)))
                                    year_signal["clicks"] += 1
            last_signal = year_signal

    return (pd.DataFrame(memberships), pd.DataFrame(rep_history), pd.DataFrame(roles),
            pd.DataFrame(events), pd.DataFrame(regs), pd.DataFrame(logins), pd.DataFrame(emails))


def dues(a):
    base = {"standard": 4200.0, "small_firm": 1900.0, "nonprofit": 1500.0}[a.dues_tier]
    return base if a.member_type == "firm" else 3100.0


def make_events():
    rows, eid = [], 0
    for year in range(2016, AS_OF.year + 1):
        eid += 1
        rows.append(dict(event_id=f"E{eid:04d}", event_name=f"Annual Congress {year + 1}",
                         event_type="conference", start_date=date(year + 1, 4, 14)))
        for k in range(10):
            eid += 1
            d = date(year, 8, 1) + timedelta(days=int(30 * k + rng.integers(0, 20)))
            rows.append(dict(event_id=f"E{eid:04d}", event_name=f"Practice Program {year}-{k + 1:02d}",
                             event_type="program", start_date=d))
    return [r for r in rows if r["start_date"] <= AS_OF]


# prospects ----------------------------------------------------------------------

def tsp(d, hour=None):
    hour = rng_p.integers(7, 20) if hour is None else hour
    return datetime(d.year, d.month, d.day, int(hour), int(rng_p.integers(0, 60)))


def engage(people, months, events, z, ramp_from=None, rates=(-1.0, -2.3, -4.0, -3.4)):
    """Email opens and clicks plus event registrations for a few people over some months.

    z is the organization's interest. ramp_from, when set, makes interest build toward the
    end of the window, the way it does in the months before an organization joins.
    """
    open_base, click_base, program_base, conference_base = rates
    regs, emails = [], []
    months = list(months)
    if not months:
        return regs, emails
    for p in people:
        pz = z + rng_p.normal(0, 0.5)
        for i, m in enumerate(months):
            ramp = 0.0 if ramp_from is None else ramp_from * i / max(len(months) - 1, 1)
            if rng_p.random() < sigmoid(open_base + 0.5 * pz + ramp):
                day = m + timedelta(days=int(rng_p.integers(1, 10)))
                if day <= AS_OF:
                    emails.append(dict(contact_id=p, campaign_id=f"NL{m:%Y%m}",
                                       event_type="open", occurred_at=tsp(day)))
                    if rng_p.random() < sigmoid(click_base + 0.6 * pz + ramp):
                        emails.append(dict(contact_id=p, campaign_id=f"NL{m:%Y%m}",
                                           event_type="click", occurred_at=tsp(day, 21)))
        first, last = months[0], date(months[-1].year + (months[-1].month == 12), months[-1].month % 12 + 1, 1)
        for e in events:
            if not (first <= e["start_date"] < last):
                continue
            i = (e["start_date"].year - first.year) * 12 + e["start_date"].month - first.month
            ramp = 0.0 if ramp_from is None else ramp_from * i / max(len(months) - 1, 1)
            base = conference_base if e["event_type"] == "conference" else program_base
            if rng_p.random() < sigmoid(base + 0.8 * pz + ramp):
                regs.append(dict(contact_id=p, event_id=e["event_id"],
                                 registered_at=tsp(e["start_date"] - timedelta(days=int(rng_p.integers(5, 90)))),
                                 registration_status="cancelled" if rng_p.random() < 0.06 else "confirmed"))
    return regs, emails


def simulate_prospects(accounts, contacts, events):
    """Activity before joining for members who joined once tracking began, plus prospects who never join."""
    regs, emails = [], []
    contacts = contacts.copy()
    contacts_by_account = contacts.groupby("account_id")["contact_id"].apply(list).to_dict()

    # members: interest builds over the months before their first July 1
    for a in accounts.itertuples():
        joined = date(a.join_year, 7, 1)
        if joined <= ACTIVITY_START:
            continue
        lead = int(rng_p.integers(3, 31))
        months_back = joined.year * 12 + joined.month - 1 - lead
        start = max(date(months_back // 12, months_back % 12 + 1, 1), ACTIVITY_START)
        people = contacts_by_account[a.account_id]
        early = list(rng_p.choice(people, size=min(len(people), 1 + rng_p.binomial(3, 0.45)), replace=False))
        contacts.loc[contacts.contact_id.isin(early), "created_at"] = tsp(start - timedelta(days=int(rng_p.integers(5, 60))))
        r, e = engage(early, month_starts(start, joined - timedelta(days=1)), events,
                      z=rng_p.normal(0.3, 0.8), ramp_from=1.0)
        regs += r
        emails += e

    # prospects that never join: interest comes and goes
    new_accounts, new_contacts = [], []
    next_account, next_contact = len(accounts), len(contacts)
    for _ in range(N_PROSPECTS):
        next_account += 1
        account_id = f"A{next_account:05d}"
        member_type = "academic" if rng_p.random() < 0.2 else "firm"
        tier = "standard" if member_type == "academic" else rng_p.choice(
            ["standard", "small_firm", "nonprofit"], p=[0.45, 0.35, 0.2])
        first_seen = date(int(rng_p.integers(2014, AS_OF.year + 1)), int(rng_p.integers(1, 13)), 1)
        new_accounts.append(dict(
            account_id=account_id, account_name=f"Organization {next_account:04d}",
            member_type=member_type, dues_tier=tier,
            region=rng_p.choice(REGIONS, p=[0.35, 0.25, 0.25, 0.15]),
            original_join_date=None, created_at=tsp(first_seen),
        ))
        people = []
        for _ in range(int(np.clip(rng_p.lognormal(0.5, 0.6), 1, 8))):
            next_contact += 1
            people.append(f"C{next_contact:06d}")
            new_contacts.append(dict(
                contact_id=people[-1], account_id=account_id,
                first_name="Contact", last_name=f"{next_contact:06d}",
                job_title=rng_p.choice(["Director", "Manager", "Principal", "Analyst", "Professor",
                                        "Program Lead", "Vice President", "Coordinator"]),
                created_at=tsp(first_seen), is_deleted=bool(rng_p.random() < 0.01),
            ))
        z, active = rng_p.normal(-0.6, 0.9), False
        for year in range(max(first_seen.year, ACTIVITY_START.year), AS_OF.year + 1):
            active = rng_p.random() < sigmoid((1.2 if active else -1.0) + 0.5 * z)
            if not active:
                continue
            start = max(date(year, 1, 1), first_seen, ACTIVITY_START)
            who = list(rng_p.choice(people, size=min(len(people), 1 + rng_p.binomial(2, 0.25)), replace=False))
            r, e = engage(who, month_starts(start, min(date(year, 12, 1), AS_OF)), events, z=z)
            regs += r
            emails += e

    contacts = pd.concat([contacts, pd.DataFrame(new_contacts)], ignore_index=True)
    return pd.DataFrame(new_accounts), contacts, pd.DataFrame(regs), pd.DataFrame(emails)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    accounts = make_accounts()
    contacts = make_contacts(accounts)
    memberships, reps, roles, events, regs, logins, emails = simulate(accounts, contacts)
    prospects, contacts, prospect_regs, prospect_emails = simulate_prospects(
        accounts, contacts, events.to_dict("records"))
    regs = pd.concat([regs, prospect_regs], ignore_index=True)
    emails = pd.concat([emails, prospect_emails], ignore_index=True)

    regs.insert(0, "registration_id", [f"R{i + 1:07d}" for i in range(len(regs))])
    logins.insert(0, "login_id", [f"L{i + 1:08d}" for i in range(len(logins))])
    emails.insert(0, "email_event_id", [f"EM{i + 1:08d}" for i in range(len(emails))])

    tables = {
        "accounts": pd.concat([
            accounts.drop(columns=["size", "engagement", "join_year"]).assign(
                original_join_date=[date(y, 7, 1) for y in accounts.join_year],
                created_at=[ts(date(max(y, 2005), 6, 1)) for y in accounts.join_year]),
            prospects,
        ], ignore_index=True),
        "contacts": contacts,
        "memberships": memberships,
        "account_rep_history": reps,
        "volunteer_roles": roles,
        "events": events,
        "event_registrations": regs,
        "portal_logins": logins,
        "email_events": emails,
    }
    for name, df in tables.items():
        df.to_parquet(OUT / f"{name}.parquet", index=False)
        print(f"{name:22s} {len(df):>9,} rows")


if __name__ == "__main__":
    main()
