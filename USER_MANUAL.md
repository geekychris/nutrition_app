# Nutrition Tracker - User Manual

## Overview

Nutrition Tracker is an iOS app designed to help you track your daily food and drink intake, monitor your macronutrients (carbohydrates and protein), and keep an eye on your calorie consumption.

## Features

- **Track Meals**: Record meals with multiple food items and drinks
- **Nutrition Database**: Built-in database of common foods and several hundred drinks
- **Smart Search**: Auto-complete suggestions as you type food or drink names
- **Automatic Calculations**: Nutrition values auto-calculate based on weight/volume
- **Daily & Weekly Summaries**: View your nutrition intake over time
- **Visual Charts**: See your calorie trends with interactive charts
- **Persistent Storage**: All data is saved locally on your device

## Getting Started

### Main Interface

The app opens on the **Today** tab. The other tabs are Meals, Summary and Settings:

1. **Meals Tab** (fork.knife icon): View and manage your recorded meals
2. **Summary Tab** (chart.bar icon): View daily and weekly nutrition summaries
![img_2.png](doc_images/img_2.png)
![img_1.png](doc_images/img_1.png)
![img.png](doc_images/img.png)
![img_3.png](doc_images/img_3.png)
## Using the App

### Today

The **Today** tab (calendar icon) shows one day at a glance. Nothing on it is mandatory.

- **Suggestions**: entries the app already knows about appear as cards. Tap **Confirm** to accept one, or **Dismiss** to hide it. With two or more, **Confirm all** accepts everything shown. **Edit** and the **Quick add** buttons appear for kinds that have an editor: Sleep, Activity and Sunlight. Stress has **Edit** but no Quick add button. Imported workouts and daylight from Apple Health appear here too.
- **Day so far**: your confirmed entries and the day's meal totals. Swipe an entry to delete it; tap it to edit it when an editor is available. Meals are edited on the Meals tab.
- **Activity**: once you have logged or confirmed an activity, chips show the three you do most often with their usual length, such as **Walk 30 min**. One tap logs it. On today it is taken to have just ended; on a past day it is put at your usual time, or noon. If Apple Health is already suggesting the same workout for that time, the tap confirms that one instead of adding a second.
- **Adding or changing an activity**: tap **Activity** under Quick add, or tap an activity under Day so far. Choose the kind (walk, run, cycle, strength, swim, yoga or other), start, duration, an optional intensity from 1 to 3, and a note.
- **Sunlight**: one value per day. If Apple Health has a daylight total it is shown (after you confirm it, if it is still a suggestion). Otherwise tap **None**, **About 15 min**, **About 30 min** or **1 hour or more**. Tapping another replaces it. You can also tap the value to edit it, which replaces an imported total too, or swipe to delete it. A day with nothing chosen is "Not logged", not zero.
- **Stress**: from 5 pm a card asks "How stressful was today?". Tap a level from 1 (calm) to 5 (very stressful) and it is saved; tap another to change it. You can then tap any of the tags (work, family, health, money, travel, other) and add a short note, or skip both. A day left unanswered can be filled in until noon the next day, on a card marked "Yesterday"; after that the card is gone and the day stays blank. If Apple Health gave a suggestion for that day, the card highlights the suggested level and shows what it rests on: tap it to confirm, or tap another. To change or remove a recorded day, tap it under **Day so far**, or swipe to delete it. There are no notifications.
- **Weight and blood pressure check-ins** (off until you turn them on under **Settings > Check-ins**): when a reading is due, a **Check-in** card appears on today's page. It starts from your last reading; type a value or use the stepper, then tap **Save**. The first time, the fields are empty. **Not now** hides the card for 3 days. A reading imported from Apple Health counts as the check-in, and the interval starts again from when it was measured. Weight follows your unit setting (kg or lb); blood pressure is systolic over diastolic in mmHg. Only values that look like typing mistakes are refused (weight 20 to 500 kg, systolic 60 to 260, diastolic 30 to 160, systolic above diastolic). There are no notifications.
- **Apple Health**: connect it under **Settings > Apple Health**. The app reads sleep, workouts, steps, time in daylight, weight, blood pressure, State of Mind, heart rate variability (HRV) and resting heart rate. It only reads; it never writes to Apple Health, and what it reads stays on the device. If you connected before stress suggestions existed, tap **Allow stress data from Apple Health** there to add the last three.
- **Stress suggestions**: for today and yesterday, the app may suggest a stress level, with its evidence. It is never recorded until you confirm it, and **Confirm all** leaves it alone. A State of Mind log gives the level from how pleasant it was (stressed, anxious, overwhelmed or worried means at least 4). Without a log, a day's average HRV at or below 75% of your usual gives "Possibly stressed" (level 4). Your usual is the middle value of the previous 30 days, and needs at least 7 days of data. A resting heart rate at least 5 bpm above usual is shown alongside, never on its own. A suggestion stays even if your HRV recovers later in the day or you delete the log: tap **Dismiss**.
- **Other days**: use the arrows at the top to go back and forward, up to today.
- **Deleting imported entries**: an entry that came from another source is hidden rather than removed, so it is not suggested again. Entries without an external source are removed for good.
- **Type it** (needs Apple Intelligence, see below): write or dictate with the keyboard what happened, for example "slept badly, walked 30 minutes, coke at 4", and tap **Read**. Each sleep, activity, sunlight or drink becomes a card; nothing is saved until you tap **Add** on it, and **Discard** drops it. The entries are for the day shown (words like "yesterday" are not read). Values you did not give (a time, an amount, a volume) are marked "assumed". An hour without am or pm is read as 7 to 11 in the morning, 12 as noon and 1 to 6 as the afternoon. "This morning", "at lunch", "this afternoon" and "this evening" give a rough time, also marked "assumed". Check each card before adding it. Food, stress and body measurements, and drinks the app does not know, are listed as "Not added". Typed entry knows the built-in drinks by their names, plus a few short words such as "coke" or "beer"; it does not look in My Drinks or at the other names that drink search accepts.
- **Turning kinds off**: under **Settings > Well-being** you can switch off Sleep, Activity, Sunlight, Stress or Body. Kinds that are off are hidden; your entries are kept.

#### Morning check-in

A card at the top of Today that covers last night and yesterday. It shows from your wake time (the end of the recorded night, or your usual wake time, 7:00 until five nights are known) until noon.

- **Last night**: the imported or usual sleep. Tap one of the five faces to rate it.
- **Yesterday, anything missing?**: up to five chips for things you usually log (on at least 4 days of the 28 before yesterday) but did not log yesterday: late caffeine (from 3 pm), alcohol, late meal (from 9 pm), exercise and stressful day (stress 4 or 5). A day runs from 5 am to 5 am.
- Tapping a chip adds your usual values and time, which you can adjust.
- **Done** saves the night and the tapped chips. Nothing is saved before that, and a chip you don't tap records nothing: not logged is not the same as "no".
- **Skip** hides the card until tomorrow and saves nothing.

Turn it off under Settings > Morning. There is no notification.

### Recording a Meal

1. **Open the Meals tab**
2. **Tap the + button** in the top-right corner
3. **Enter a meal name** (e.g., "Breakfast", "Lunch", "Dinner")
4. **Add foods and drinks** to your meal

### Adding Food Items

1. **Tap "Add Food"** in the Foods section
2. **Start typing a food name** - suggestions will appear automatically
3. **Select a food from suggestions** or continue typing your own
4. **Enter the weight in grams**
   - If you selected from suggestions, nutrition values auto-populate for 100g
   - Change the weight and values will recalculate automatically
5. **Review nutrition values**:
   - Carbohydrates (g)
   - Protein (g)
   - Calories (kcal)
6. **Tap "Add Food"** to add to your meal

#### Food Database Categories

The app includes foods in these categories:
- **Protein**: Eggs, chicken, salmon, tuna, beef, pork, turkey, ham, bacon, tofu
- **Vegetables**: Broccoli, spinach, carrots, cauliflower, green beans, asparagus, peppers, tomatoes
- **Carbs**: White rice, brown rice, pasta, bread, oatmeal, quinoa, potatoes
- **Fruits**: Apple, banana, orange, strawberries, blueberries, grapes, avocado
- **Dairy**: Milk, cheese, Greek yogurt, butter
- **Nuts & Seeds**: Almonds, peanuts, walnuts, peanut butter

### Adding Drinks

1. **Tap "Add Drink"** in the Drinks section. The sheet opens on your favorite and recent drinks, then common ones. Recent drinks are the ones in your meals.
2. **Add a recent or favorite in one tap** with its **+** button: it uses the serving you had last.
3. Otherwise **search** (part of a name or another name works: "coke", "flat white", "IPA") or browse a category.
4. **Tap a serving** (for example Tall, Grande, Pint or Shot), or **Custom** to type a volume in ml or fl oz.
5. Check the one-line summary, for example "Grande Oat Latte · … kcal · … mg caffeine", and the drink's time.
6. **Tap "Save"**.

The numbers are hidden unless you tap **Edit**. Picking another serving after changing a number recalculates from the drink's values. A changed drink that you saved in a meal comes back that way under Recent. The star marks a favorite, which keeps the numbers you had when you starred it or last added it.

#### Online search and your own drinks

- **Search online** looks up branded and common beverages in USDA FoodData Central. It needs a network connection (the built-in list works offline), and you can add your own free API key in Settings if you hit the rate limit.
- **Custom drink** starts with the fields open for you to fill in.
- **Save to My Drinks** (on for online results, off for custom drinks) keeps the drink for later. Swipe to delete one.
- Favorites and My Drinks are kept on this device only; they do not sync through iCloud. Recent drinks follow your meals.

#### Drink Database Categories

The app includes several hundred drinks: coffee-shop drinks by milk, teas, sodas, energy and sports drinks, juices and smoothies, milks and plant milks, protein shakes, kombucha, water, beers, wines, spirits, cocktails and hard seltzer. Values are per 100 ml and come from USDA FoodData Central, a retailer's product listing (Celsius), the app's earlier list, or stated estimates (for example craft beer styles, matcha and cold brew).

### Saving a Meal

1. **Review the Total Nutrition** section at the bottom
2. **Tap "Save Meal"** when done
3. The meal is saved with the current date and time

### Viewing Meals

In the **Meals tab**, you'll see:
- List of all meals, sorted by most recent first
- Meal name and date
- Foods and drinks in each meal
- Total nutrition for each meal (carbs, protein, calories)

**To delete a meal**: Swipe left on any meal and tap Delete

### Viewing Summaries

The **Summary tab** has two views of your meals, **Daily** and **Weekly**, plus **Sleep**, **Activity**, **Sunlight** and **Stress** (each shown while that kind is turned on), and **Body** once a check-in is turned on:

#### Daily View

- **Last 7 Days Chart**: Bar chart showing daily calorie intake
- **Daily Breakdown**: Cards for each day showing:
  - Date
  - Total carbohydrates (g)
  - Total protein (g)
  - Total calories
  - Number of meals

#### Weekly View

- **Weekly Trends Chart**: Line chart showing calorie trends over 4 weeks
- **Weekly Breakdown**: Cards for each week showing:
  - Week start date
  - Total carbohydrates (g)
  - Total protein (g)
  - Total calories

#### Sleep View

Duration and quality over 7 or 30 days, with weekly averages.

#### Activity View

Active minutes per week for the last 8 weeks, by kind. Only confirmed activities count, and weeks without any are left out.

#### Sunlight View

Daily time in daylight over 7 or 30 days, with the average of the days that have a value. A day without one shows "—" and does not count as zero.

#### Stress View

The stress level of each day over **7 days** or **30 days**, with the average of the recorded days, how many days that is, a chart and a list with any tags. A day with nothing recorded is shown as "—" and left out of the average; it is not counted as calm.

#### Body View

Weight and blood pressure over the last 12 months, each with its latest reading and date. It shows the numbers only. It appears once a weight or blood pressure check-in is turned on, while Body is on under **Settings > Well-being**.

Switch between views using the control at the top (a menu when there are more than six views).

### Insights

**Weekly summary**, at the top, words up to three of the findings for the period you have selected (30 or 90 days) in a few sentences. With Apple Intelligence the on-device model writes it; the app checks that text before showing it: every number must appear in the findings and stay with its own finding, and wording that reads as advice or a cause is refused. Otherwise it shows its own plain text. The check works on wording and cannot catch everything, so go by the cards below, which are the exact figures. The cards below are the exact figures.

The **Insights** tab looks back over the last 30 or 90 days and shows what has tended to go with your sleep and your stress, for example: "On days with caffeine after 3 pm, you slept 40 minutes less on average (9 days vs 17)." At most five are shown, each with the number of days behind it. These are things that happened together in your own data; they do not show that one causes another, and this is not medical advice.

A pattern needs at least 14 usable days, at least 5 on each side, and a difference of at least 30 minutes of sleep or half a point out of five. Until there is enough, the screen says what is missing ("6 more nights to go"). Activity and sunlight compare days with at least 30 minutes against the rest when there are at least 5 of each; otherwise, like caffeine, meals and stress, they compare higher days with lower ones. Days without an entry are left out, never counted as zero, with one exception: a day with no activity counts as a day without activity if an activity was recorded in the week before it, unless a suggested activity for that day is still waiting for your review. A day with a drink of unknown caffeine is left out of the caffeine comparisons.

On the **Today** tab, **What was different about this day?** compares a day with your typical day (the middle value of the 28 days before) and lists up to three differences. While the day is still going, only what is already more or later than usual is listed (and stress). For a day with a recorded night there is also **What was different before this night?**

Sleep, activity, sunlight and stress can only be used once they are recorded.

### AI features

**Settings > AI features** turns the model's wording and **Type it** on or off (on by default). They need iOS 26 or later and a device with Apple Intelligence turned on; Settings says why when they are unavailable. Everything runs on your device.

## Tips & Best Practices

### Accurate Tracking

- **Weigh your food**: Use a kitchen scale for accurate measurements
- **Log immediately**: Record meals right after eating for best accuracy
- **Be specific**: Use descriptive meal names to track eating patterns

### Using the Database

- **Standard portions**: Database values are per 100g for foods and per 100ml for drinks
- **Common measurements**:
  - 1 cup of rice (cooked) ≈ 150-200g
  - 1 chicken breast ≈ 150-200g
  - 1 can of soda ≈ 330ml
  - 1 glass of wine ≈ 150ml
  - 1 beer (bottle/can) ≈ 330-355ml

### Custom Foods

If a food isn't in the database:
1. Type the name anyway
2. Manually enter the nutrition values from the product label
3. The app will remember your entry for that meal

## Understanding Your Data

### Macronutrients

- **Carbohydrates**: Primary energy source (4 calories per gram)
- **Protein**: Building blocks for muscles and tissues (4 calories per gram)
- **Fats**: Not currently tracked (9 calories per gram)

### Calorie Tracking

The app tracks total calories, which come from carbohydrates, proteins, and fats. Note that the app's calorie calculations may not account for all fat content, as only carbs and protein are explicitly tracked.

### Daily Goals (Not Built-In)

The app doesn't set goals, but common guidelines:
- **Average adult**: 2000-2500 calories/day
- **Protein**: 0.8-1.0g per kg of body weight
- **Carbohydrates**: 45-65% of total calories

Consult a nutritionist for personalized recommendations.

## Data & Privacy

- **All data is stored locally** on your device
- **No cloud sync**: Data is not transmitted or stored externally
- **Data persistence**: Data is saved using iOS UserDefaults
- **Backup**: Data is included in iOS device backups

## Troubleshooting

### Issue: Can't find a food/drink
**Solution**: Type the full name or a close match. For drinks, try **Search online** or **Custom drink**.

### Issue: Wrong nutrition values after selecting from database
**Solution**: Adjust the weight/volume first, then values will recalculate. Or manually edit the values.

### Issue: Meal won't save
**Solution**: Ensure meal has a name and at least one food or drink item.

### Issue: Lost all my data
**Solution**: Check if you restored your device or switched devices. Data is local only - restore from iOS backup if needed.

### Issue: Chart not showing data
**Solution**: You need at least 2 days of data for charts to display properly.

## Support & Feedback

This is a personal nutrition tracking app. For issues or feature requests, contact the app developer.

## Version Information

- **Platform**: iOS (SwiftUI)
- **Minimum iOS**: iOS 16.0 or later
- **Storage**: Local device storage only
- **Languages**: English
