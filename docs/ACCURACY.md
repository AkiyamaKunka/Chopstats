# Measuring the estimates

`scripts/accuracy_bench.py` compares the calories and macros that the AI
gives for a photo with the values of food that was weighed. It is for a
developer who wants to change the photo prompt, the model, the thinking
effort or the photo size, and to see whether the change helps.

**The app, its pages and the store text never state an accuracy
percentage.** A result of this tool is for choosing between two ways of
asking. It holds for one set of photos, one model and one day. On a
product page it would read as a promise about somebody else's dinner.

## What it measures

Each photo goes through the same code as a photo sent to
[your own server](SERVER.md): the same resizing, the same prompt, the same
call. The answer is the plain one: one photo, no dietary profile, in
English, before anybody corrects it. The report compares its totals with
the weighed values.

The AI calls are real, and they count against your plan or key. The tool
says how many it will make, and makes none without `--yes`. No test and no
CI job makes a real call. The tool downloads no photos and no data. For a
`glm` photo, `npx` fetches Zhipu's vision server from npm, as on your
server.

## What you need

- **Photos**, one for each dish, in a folder outside this repository.
- **Weighed values**, in a CSV file (UTF-8) with a line for each photo.
  Leave a value empty if you do not have it, but keep its comma. The last
  two columns are optional: `mass_g` is kept but not compared, and each
  `group` gets a table of its own.

  ```
  photo,kcal,protein_g,carbs_g,fat_g,mass_g,group
  lunch/fried-rice.jpg,640,21,82,25,410,wok
  lunch/oatmeal.jpg,310,11,52,,,plain
  ```

  Write 1200, not 1,200: a line with a value too many or too few is left
  out, and the tool names it.

  The values are for the food in the photo. Weigh every raw ingredient,
  the oil and the sugar too, and add up the values of a food table. If the
  plate holds only a part of what you cooked, weigh the part and the whole.
- **The server's packages** (`pip install -r requirements.txt`), and its
  [sign-in or key](SERVER.md#subscription-backends-claude--glm--doubao)
  for the service you name.

[Nutrition5k](https://github.com/google-research-datasets/Nutrition5k) is a
public set of weighed cafeteria plates. If you have it, add
`--format nutrition5k`. Its folder `imagery/realsense_overhead` holds the
photos, and its files `metadata/dish_metadata_cafe1.csv` and
`metadata/dish_metadata_cafe2.csv` the weighed values.

## Run it

```bash
python3 scripts/accuracy_bench.py analyze \
  --photos ~/weighed/photos --truth ~/weighed/truth.csv \
  --backend claude --model opus --limit 60 \
  --out outputs/accuracy/opus.jsonl
```

This says what it would send, and to whom. With `--yes` it sends the
photos, one at a time, and writes each answer to the `--out` file at once.
Stop it whenever you like: the same command goes on where it was, and asks
again about the photos that failed. It stops by itself when the plan
refuses, when a key has no free requests left for the day, or when three
photos in a row fail. If you put another picture in the place of a photo, it
is asked again, and the old answer no longer counts.

Only you can read the file, and inside this repository it may only be in
`outputs/`, which git ignores. No key is printed or written.

| Option | What it changes |
| --- | --- |
| `--backend` | who gets the photos: `claude`, `glm`, `doubao` or `gemini` |
| `--model` | the model, for `claude` and `gemini`. Without it, the server's own setting |
| `--effort` | the thinking effort, for `claude`: `low`, `medium` or `high` |
| `--max-side` | the longest side of the photo that is sent, in pixels. A photo is made smaller, never larger |
| `--prompt-file` | the photo prompt. Copy `shared/prompts/food_detection_prompt.txt` and change the copy |
| `--limit`, `--seed` | send only that many photos, drawn at random. Another seed draws others, and a larger limit keeps the photos of a smaller one |
| `--repeat` | ask that many times about each photo, because an answer varies from one time to the next |

One file holds one way of asking: another model, effort, photo size or
prompt needs another `--out`. A short name such as `opus` moves on to a newer
model with an update of Claude Code. The file notes which model answered, so
a run stops when another one does, and says how to go on.

Then compare the two files:

```bash
python3 scripts/accuracy_bench.py report \
  outputs/accuracy/opus.jsonl outputs/accuracy/opus-new-prompt.jsonl
```

If you correct a weighed value or a group later, give the CSV file to the
report with `--truth`. No photo has to be sent again.

## What the numbers mean

| Column | Meaning |
| --- | --- |
| photos | the photos with a weighed value and a number in the answer. A photo asked several times counts once, with the average of its errors |
| mean abs. error | how far off an estimate is on average, too high or too low |
| median abs. error | half of the photos are off by no more than this. Much smaller than the mean: a few photos are far off |
| mean error | the direction: `low` means that the estimates are too small on average |
| error in % of weighed | all errors together, as a share of all that was weighed. Large meals count more than small ones |
| % of photos within 20 % | the photos whose estimate is at most 20 % off |

First read the line above the tables. A photo that failed, or in which the
model saw no food, is in none of the numbers. So a change that makes the
model give up on hard photos can look like a better one.

Then look at the photos that the report names as furthest off. A slip in
your own file, such as a line that moved by one column, shows up there.

If the prompt asks for them, the report also shows the fat and sugar that
the model says were added to the food. Compare the fat with the oil you
weighed.

**Two files.** For each photo that both runs answered, the report subtracts
the error of the first from the error of the second. The 95 % interval
shows how much the result depends on which photos are in the set: it comes
from drawing them again at random, 2,000 times. If the interval holds zero,
the report says "no difference shown". The two may still differ, but these
photos cannot tell.

Chance can name a winner too. Of two ways that are equally good, one looks
better in about one comparison of ten when there are ten photos, and in
about one of fifteen when there are 40. With fewer than ten photos the
report never names a winner. So plan on 40 or more in each group you want
to judge, and decide beforehand which row counts: each row is one more
chance.

## What the numbers do not mean

- **One set of photos is not everybody's food.** Nutrition5k is plates from
  cafeterias in California, taken from above by a fixed camera. It is not
  Chinese home cooking, where much of the energy can be oil that a photo
  does not show. For that, weigh your own dishes.
- **A model may have seen a public data set** while it was trained.
- **The weighed values have errors too**: the food table, the oil left in
  the pan, a slip of the pen.
- **A result ages.** A service may change a model behind its name. Claude
  Code sends a text of its own along with the prompt, and an update can
  change it. The run file notes neither, so make the two runs of a
  comparison close together.
- **One service says nothing about another**, and the tool reaches only the
  four that the server can ask.
- **Claude Code has settings of its own**, and it runs `glm` and `doubao`
  too. Variables that would change who is asked, who pays, the model or the
  effort, such as `ANTHROPIC_API_KEY`, are not used, and the tool names the
  ones it finds. About its file `settings.json` the tool can only warn you.
  Claude Code also sends along each `CLAUDE.md` in the folders above the one
  it works in, such as `~/CalorieTracker` and your home folder, and the run
  file does not note that. To leave less open, name both `--model` and
  `--effort`.

On a server with little memory, do not run the tool next to the service: it
starts a Claude Code process of its own for every photo.
