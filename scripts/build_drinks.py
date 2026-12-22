#!/usr/bin/env python3
"""Builds dataset/DRINKS.csv (values per 100 ml) from scripts/drinks_manifest.csv and USDA FNDDS.

1. Download FoodData_Central_survey_food_json_2024-10-31.zip (public domain) from
   https://fdc.nal.usda.gov/fdc-datasets/ and unzip it into its own empty directory.
2. From the repository root: python3 -I scripts/build_drinks.py /path/to/surveyDownload.json

Manifest rows are one of:
  fdc     ref = fdcId
  recipe  ref = part:fraction+part:fraction, a part being an fdcId or @<name of an earlier row>;
          a filled nutrient column overrides the computed one (say so in the source)
  legacy  the app's v1.0 calories, carbs, protein and caffeine, typed in the manifest;
          sugar, fat and alcohol come from the FDC food in ref
  manual  values typed in the manifest
FDC weights are taken as volumes (density 1). Alcohol is converted from grams to % ABV.
"""
import csv
import json
import os
import sys

NUTRIENTS = {1008: "calories", 1005: "carbs", 2000: "sugar", 1003: "protein",
             1004: "fat", 1057: "caffeine", 1018: "alcohol"}
FIELDS = ["calories", "carbs", "sugar", "protein", "fat", "caffeine", "alcohol"]
HEADER = ["name", "category", "synonyms", *FIELDS, "servings", "source"]
CATEGORIES = ["Coffee", "Tea", "Soda", "Energy", "Sports", "Juice", "Smoothie", "Milk",
              "Plant Milk", "Protein", "Kombucha", "Water", "Beer", "Wine", "Spirits",
              "Cocktail", "Hard Seltzer", "Other"]


def fail(message):
    sys.exit("build_drinks: " + message)


def load_fdc(path):
    with open(path, encoding="utf-8") as handle:
        data = json.load(handle)
    foods = {}
    for food in data["SurveyFoods"]:
        values = {}
        for entry in food["foodNutrients"]:
            field = NUTRIENTS.get(entry["nutrient"]["id"])
            if field and entry.get("amount") is not None:
                values[field] = float(entry["amount"])
        if "alcohol" in values:
            values["alcohol"] /= 0.789
        foods[str(food["fdcId"])] = values
    return foods


def mix(name, ref, foods, done):
    parts = []
    for part in ref.split("+"):
        key, fraction = part.rsplit(":", 1)
        source = done.get(key[1:]) if key.startswith("@") else foods.get(key)
        if source is None:
            fail(f"{name}: unknown ingredient {key}")
        parts.append((source, float(fraction)))
    if abs(sum(fraction for _, fraction in parts) - 1) > 0.001:
        fail(f"{name}: fractions do not sum to 1")
    # A value unknown in any part is unknown in the mix.
    return {field: sum(values[field] * fraction for values, fraction in parts)
            for field in FIELDS if all(field in values for values, _ in parts)}


def number(value):
    return "" if value is None else f"{round(value, 1):g}"


def main():
    if len(sys.argv) != 2:
        fail("usage: build_drinks.py surveyDownload.json")
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    foods = load_fdc(sys.argv[1])
    done, output, seen = {}, [], set()
    with open(os.path.join(root, "scripts", "drinks_manifest.csv"), encoding="utf-8", newline="") as handle:
        rows = list(csv.DictReader(handle))
    for row in rows:
        name = row["name"]
        if name.lower() in seen:
            fail(f"duplicate name {name}")
        seen.add(name.lower())
        typed = {field: float(row[field]) for field in FIELDS if row[field] != ""}
        if row["kind"] == "fdc":
            if row["ref"] not in foods:
                fail(f"{name}: no FDC food {row['ref']}")
            values = foods[row["ref"]]
        elif row["kind"] == "recipe":
            values = {**mix(name, row["ref"], foods, done), **typed}
        elif row["kind"] == "legacy":
            if row["ref"] not in foods:
                fail(f"{name}: no FDC food {row['ref']}")
            borrowed = foods[row["ref"]]
            values = {**{k: borrowed[k] for k in ("sugar", "fat", "alcohol") if k in borrowed}, **typed}
        elif row["kind"] == "manual":
            values = typed
        else:
            fail(f"{name}: unknown kind {row['kind']}")
        missing = [field for field in ("calories", "carbs", "protein") if field not in values]
        if missing or row["category"] not in CATEGORIES:
            fail(f"{name}: missing {missing} or bad category {row['category']!r}")
        if any('"' in (row[key] or "") for key in ("name", "synonyms", "servings", "source")):
            fail(f"{name}: double quotes are not supported by the app's parser")
        done[name] = values
        output.append([name, row["category"], row["synonyms"],
                       *[number(values.get(field)) for field in FIELDS],
                       row["servings"], row["source"]])
    output.sort(key=lambda r: (CATEGORIES.index(r[1]), r[0].lower()))
    with open(os.path.join(root, "dataset", "DRINKS.csv"), "w", encoding="utf-8", newline="") as handle:
        writer = csv.writer(handle, lineterminator="\n")
        writer.writerow(HEADER)
        writer.writerows(output)
    print(f"wrote {len(output)} drinks to dataset/DRINKS.csv")


if __name__ == "__main__":
    main()
