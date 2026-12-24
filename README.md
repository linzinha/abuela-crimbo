# abuela-crimbo

## snapcheck.ash:
snapcheck <player> per-section summary
snapcheck <player> has <thing>[, <thing>...] owned or not, with price
snapcheck <player> missing [sections] [buyable] [inv] [hc] [fresh] [sort=price]

buyable = tradeable only; inv = only what's in your inventory

Quote names with spaces: snapcheck "Sir Dinklege" missing familiars

Sections: skills tattoos trophies familiars mritems basement coolitems discoveries consumption all, or part of a sub-heading (crimboku, hobopolis, pocket_familiars)

Default sections: coolitems,familiars,skills,mritems (prop snapcheck_defaultSections)

example: `snapcheck Khlamedaea missing sort=price`

## dnotc.ash
dnotc <qty item>, <qty item> to <player> [nofill] [dry] [|| message]

example: `dnotc 1 Holiday Fun!, 1 Sleaze Wad to Khlamedaea || Merry Crimbo!`
