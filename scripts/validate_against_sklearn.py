"""Check the in-SQL fit against scikit-learn.

Refits every model in renewal_model_fit with LogisticRegression(C=1) on the same rows
and fails if any coefficient differs by more than the tolerance (4 decimal places).

Run after `dbt build`: python scripts/validate_against_sklearn.py
"""

import sys
from pathlib import Path

import duckdb
import numpy as np
from sklearn.linear_model import LogisticRegression
from sklearn.preprocessing import StandardScaler

TOLERANCE = 0.5e-4
DB = Path(__file__).resolve().parents[1] / "membership_retention.duckdb"

con = duckdb.connect(str(DB), read_only=True)
fits = con.sql("select * from main.renewal_model_fit order by model_id").df()
training = con.sql("select * from main.renewal_training").df()

worst = 0.0
for fit in fits.itertuples():
    inputs = list(fit.input_names[1:])
    rows = training[training.segment == fit.segment]
    if fit.fold == "backtest":
        rows = rows[rows.renewal_cycle_start_year < fit.trained_through_year]
    else:
        rows = rows[rows.renewal_cycle_start_year <= fit.trained_through_year]

    x = StandardScaler().fit_transform(rows[inputs].to_numpy(dtype=float))
    model = LogisticRegression(C=1.0, tol=1e-12, max_iter=10_000)
    model.fit(x, rows.lapsed.to_numpy())

    sklearn_weights = np.concatenate([model.intercept_, model.coef_[0]])
    sql_weights = np.array(fit.standardized_weights)
    gap = np.max(np.abs(sklearn_weights - sql_weights))
    worst = max(worst, gap)
    print(f"{fit.model_id:26s} rows {len(rows):>5}  largest gap {gap:.2e}")

print(f"\nlargest gap across all models: {worst:.2e} (tolerance {TOLERANCE:.0e})")
if worst > TOLERANCE:
    sys.exit("in-SQL fit does not match scikit-learn")
print("in-SQL fit matches scikit-learn to 4 decimal places")
