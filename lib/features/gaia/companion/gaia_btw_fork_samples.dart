part of 'gaia_btw_fork_showcase.dart';

typedef _Message = ({bool mine, String text});

/// A made-up chat with a side question to fork.
class _Sample {
  const _Sample({
    required this.name,
    required this.note,
    required this.title,
    required this.messages,
    this.after = 0,
    required this.question,
    required this.answer,
    this.quote,
    this.others = const [],
    this.peek = false,
  });

  final String name;
  final String note;
  final String title;
  final List<_Message> messages;

  /// How many of them came after the question.
  final int after;

  /// How many of [messages] came before the question, which its fork copies.
  int get copied => messages.length - after;

  final String question;
  final String answer;
  final String? quote;

  /// The chat's other side questions, listed over the card.
  final List<String> others;

  /// The new chat opens with the question half above its top, as a reply
  /// just taller than the chat would have it.
  final bool peek;
}

const _Message _tripAsk = (
  mine: true,
  text: 'Plan a long weekend in Lisbon for two. We like food and walking.',
);
const _Message _tripPlan = (
  mine: false,
  text:
      'Here is a relaxed three days:\n\n'
      '1. **Friday:** Alfama on foot, then dinner near Graça.\n'
      '2. **Saturday:** Belém in the morning, LX Factory after lunch.\n'
      '3. **Sunday:** the market at Campo de Ourique, then the ferry to '
      'Cacilhas for sunset.\n\n'
      'Everything is walkable apart from Belém, which is a short tram ride.',
);
const _Message _tripDinner = (
  mine: true,
  text: 'Nice. Book-ahead places for Saturday dinner?',
);
const _Message _tripDinners = (
  mine: false,
  text:
      'Reserve a week ahead for either of these:\n\n'
      '- **A small tasca** in Campo de Ourique, for petiscos.\n'
      '- **A seafood place** by the river, for a longer evening.\n\n'
      'I would take the tasca: it is close to where Sunday starts.',
);
const _trip = [_tripAsk, _tripPlan, _tripDinner, _tripDinners];

const _Message _codeAsk = (
  mine: true,
  text: 'Why does my list jump when new rows load at the top?',
);
const _Message _codeReply = (
  mine: false,
  text:
      'The scroll offset is measured from the start, so rows added there push '
      'what you were reading down by their height.\n\n'
      '```dart\nListView.builder(\n  reverse: true,\n  itemCount: rows.length,\n'
      '  itemBuilder: (context, i) => RowTile(rows[i]),\n);\n```\n\n'
      'Reversed, the offset counts from the end, and older rows land past it.',
);

const _breadMessages = <_Message>[
  (mine: true, text: 'My sourdough comes out dense. What should I check?'),
  (
    mine: false,
    text:
        'Most often it is under-proofed. Let the dough grow by about half '
        'before shaping, and go by the dough rather than the clock.',
  ),
];
const _breadDay =
    '## Morning\n\nFeed the starter and leave it somewhere warm. It is '
    'ready when it has doubled and a spoonful floats.\n\n'
    '| Time | Step |\n|---|---|\n| 08:00 | Feed the starter |\n'
    '| 12:00 | Mix flour and water |\n| 13:00 | Add starter and salt |\n'
    '| 18:00 | Shape |\n\n'
    '## Midday\n\nMix the flour and water and rest them for an hour. This '
    'starts the gluten without any kneading. Then work in the starter and '
    'the salt until the dough feels even.\n\n'
    '## Afternoon\n\nEvery half hour, fold it:\n\n'
    '1. Wet your hands.\n2. Lift one side and stretch it up.\n'
    '3. Fold it over the middle.\n4. Turn the bowl and repeat.\n\n'
    'Four rounds is plenty. After that leave it alone until it has grown '
    'by half, with bubbles at the edge of the bowl.\n\n'
    '## Evening\n\nTurn it out gently, shape it into a tight ball and rest '
    'it for twenty minutes. Shape it again, put it seam up in a floured '
    'basket, cover it and chill it overnight.\n\n'
    '## The next day\n\nHeat the oven with the pot inside, as hot as it '
    'goes, for 45 minutes. Score the loaf and bake it covered for 20 '
    'minutes, then uncovered for 25 until it is a deep brown.\n\n'
    'Let it cool for at least an hour. Cut too soon, the crumb turns '
    'gummy, which looks just like under-proofing.';

/// More of [_breadDay], for an answer far longer than the chat.
const _breadTroubles =
    '\n\n## If it goes wrong\n\n'
    '**Flat and spreading.** Over-proofed, or shaped too loosely. Shorten '
    'the rise next time, and shape it tighter, dragging it toward you on an '
    'unfloured bench until the skin feels taut.\n\n'
    '**Dense with big holes at the top.** Under-proofed. Give it longer, '
    'somewhere warmer, and go by the dough: it should feel airy and wobble '
    'when you shake the bowl.\n\n'
    '**Pale crust.** The oven or the pot was not hot enough. Heat both for '
    'the full 45 minutes, and leave the lid off for longer at the end.\n\n'
    '**Burnt base.** Put a baking sheet on the rack under the pot, or a '
    'handful of semolina in it, to keep the bottom from scorching.\n\n'
    '**Sour enough to notice.** The starter was past its peak. Use it '
    'sooner after feeding, or keep the overnight rest in the fridge '
    'shorter.\n\n'
    '**Gummy crumb.** Cut too soon, or baked too short. Bake until it sounds '
    'hollow when tapped underneath, and wait the full hour.\n\n'
    '## Keeping it\n\n'
    'Leave it cut side down on a board for the first day. After that, wrap '
    'it in a cloth, not plastic, which softens the crust. Slice and freeze '
    'what you will not eat in three days, and toast it straight from the '
    'freezer.\n\n'
    '## Next time\n\n'
    'Once a plain loaf comes out well twice in a row, try swapping a fifth '
    'of the flour for whole wheat or rye. Both drink more water, so add a '
    'splash more, and expect the rise to go a little faster.';

const _samples = [
  _Sample(
    name: 'Short answer',
    note: 'One line in, one line out, at the end of the chat.',
    title: 'Lisbon weekend',
    messages: _trip,
    question: 'Do I need a plug adapter there?',
    answer:
        'Coming from the US or UK, yes: Portugal uses types C and F, at 230 V.',
  ),
  _Sample(
    name: 'Code',
    note: 'A highlighted block, which wraps differently in the chat.',
    title: 'List jumps on load',
    messages: [_codeAsk, _codeReply],
    question: 'How would I keep the position without reversing it?',
    answer:
        'Measure the extent before and after, and correct by the difference:\n\n'
        '```dart\nfinal before = position.maxScrollExtent;\n'
        'setState(() => rows.insertAll(0, older));\n'
        'WidgetsBinding.instance.addPostFrameCallback((_) {\n'
        '  final grown = position.maxScrollExtent - before;\n'
        '  position.jumpTo(position.pixels + grown);\n});\n```\n\n'
        'It shows one frame in the wrong place, which reversing avoids.',
  ),
  _Sample(
    name: 'Long answer',
    note:
        'Scrolls in the panel and fills the chat, which opens at its end, so '
        'the question is out of view.',
    title: 'Learning to bake bread',
    messages: _breadMessages,
    question: 'Walk me through a whole bake day, start to finish.',
    answer: _breadDay,
  ),
  _Sample(
    name: 'Very long answer',
    note:
        'Far longer than the chat, so the answer has too far to go to follow, '
        'and fades across.',
    title: 'Learning to bake bread',
    messages: _breadMessages,
    question: 'Walk me through a whole bake day, start to finish.',
    answer: _breadDay + _breadTroubles,
  ),
  _Sample(
    name: 'Half-hidden question',
    note:
        'The reply is just taller than the chat, which opens at its end, so '
        'the question is half above its top.',
    title: 'Learning to bake bread',
    messages: _breadMessages,
    question: 'Walk me through a whole bake day, start to finish.',
    answer: _breadDay,
    peek: true,
  ),
  _Sample(
    name: 'Asked mid-chat',
    note:
        'The chat went on after it was asked. The later messages are not in '
        'the fork.',
    title: 'Lisbon weekend',
    messages: [
      ..._trip,
      (mine: true, text: 'Book the tasca for 8. What should we pack?'),
      (
        mine: false,
        text:
            'Layers, and shoes with grip: the tiled pavements are slick when '
            'wet. A light jacket is enough for the evenings.',
      ),
    ],
    after: 4,
    question: 'Is the ferry to Cacilhas covered by the metro card?',
    answer:
        'Yes, with credit loaded on it. The crossing takes about ten minutes, '
        'and boats are frequent until late.',
  ),
  _Sample(
    name: 'Several, with a quote',
    note: "The panel's list over the card, and a quote on the question.",
    title: 'Lisbon weekend',
    messages: _trip,
    quote: 'A small tasca in Campo de Ourique, for petiscos',
    question: 'What are petiscos?',
    answer:
        'Small plates to share, much like tapas. Look out for:\n\n'
        '- **Pica-pau:** beef in garlic and white wine\n'
        '- **Peixinhos da horta:** green beans in batter\n'
        '- **Ameijoas:** clams with coriander',
    others: [
      'Do I need a plug adapter there?',
      'How late do kitchens stay open on a Sunday?',
      'Is tap water fine to drink?',
    ],
  ),
  _Sample(
    name: 'Long question',
    note: 'A question of several lines, whose bubble nearly fills the chat.',
    title: 'List jumps on load',
    messages: [_codeAsk, _codeReply, ..._trip],
    question:
        'I have a list that is grouped by day, with sticky headers, where older '
        'days load as I scroll up and new ones arrive at the bottom while I am '
        'reading. Would reversing it still work there, or do the headers end up '
        'sticking to the wrong edge and the groups come out upside down?',
    answer:
        'It works, but build each group as one item so its header stays above '
        'its rows. The headers then need to pin to the far edge, which most '
        'sticky header packages have an option for.',
  ),
  _Sample(
    name: 'Almost empty chat',
    note: 'One exchange, so little history moves.',
    title: 'Quick sum',
    messages: [
      (mine: true, text: 'What is 18% of 240?'),
      (mine: false, text: '43.2'),
    ],
    question: 'And as a fraction?',
    answer: '216/5.',
  ),
];
