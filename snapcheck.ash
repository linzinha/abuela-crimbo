script "snapcheck.ash";

// snapcheck.ash - read anyone's av-snapshot page from inside KoLmafia and answer
// "do they have X?" or "what are they missing in these sections?".
//
// The av-snapshot server only returns HTML, so this reads the page and uses the
// colour class on each cell (hcperm/perm, fam_have, ...) to tell owned from missing.
// The player must have run av-snapshot.ash at least once; the answer is only as
// fresh as their last snapshot (the date is printed).
//
// Usage (gCLI):
//   snapcheck <player>                              per-section have/total summary
//   snapcheck <player> has <thing>[, <thing>...]   is each thing owned? (partial names OK)
//   snapcheck <player> missing [sections] [options]
//   snapcheck help
//
//   Player names with spaces go in quotes:  snapcheck "Sir Dinklege" missing familiars
//   Leave the player out to check yourself:  snapcheck missing coolitems buyable
//
// Sections (comma or space separated; default: prop snapcheck_defaultSections):
//   skills tattoos trophies familiars mritems basement coolitems discoveries consumption all
//   or any part of a sub-heading on the page: crimboku, hobopolis, "pocket", ...
//   (use _ for spaces in a sub-heading: pocket_familiars)
//
// Options:
//   buyable   only list what can come from a tradeable item (cool items, Mr. Items,
//             Basement gear, familiars via hatchling or Mr. Store box, skills via a
//             tradeable skillbook), with prices and a total
//   hc        count skills permed only in softcore as missing
//   fresh     price with a mall search when the stored price is missing or > 7 days old
//   inv       only what YOU have in inventory (the item, the skillbook or the familiar's
//             hatchling/box), with a "You have" column - e.g. what you could give them
//   sort=price  most expensive first (default: page order)
//
// Every missing row shows a price: the mall price if the item is tradeable,
// "untradeable" if it isn't (Thwaitgolds, most Mr. Store familiars once unboxed),
// and "-" when nothing in mafia gives it (tattoos, trophies, discoveries).
//
// Props: snapcheck_defaultSections (default "coolitems,familiars,skills,mritems")

record cell {
	string h1;      // top heading (Skills, Familiars, Cool Items, ...)
	string h2;      // sub heading ("" if the cell sits before the first one)
	string name;    // display name
	string link;    // wiki link target (real name for skills and trophies)
	string raw;     // name before entity decoding
	string status;  // have, sc, hatchling, outfit, missing
	int qty;        // "xN" on cool items
};

// one row of av-snapshot-mritems.txt (id, type, item, familiar/skill/other, ...)
record mrrow { string kind; string thing; string other; string a; string b; string c; string d; string e; string f; };

cell [int] CELLS;
string SNAP_WHEN = "";
item [familiar] FAM_BOX;     // Mr. Items rows: familiar -> its store item
boolean [string, item] SKILL_ITEMS;   // lower-case skill name -> items that teach it

boolean OPT_BUYABLE = false;
boolean OPT_HC = false;
boolean OPT_FRESH = false;
boolean OPT_SORTPRICE = false;
boolean OPT_INV = false;

string sc_trim(string s) {
	return replace_all(create_matcher("^\\s+|\\s+$", s), "");
}

string sc_squash(string s) {
	return sc_trim(replace_all(create_matcher("\\s+", s), " "));
}

string sc_strip(string s) {
	return sc_squash(replace_all(create_matcher("<[^>]*>", s), " "));
}

boolean has_word(string list, string word) {
	foreach i, w in split_string(list, " ") {
		if (w == word) return true;
	}
	return false;
}

string status_from_class(string cls, string h1) {
	if (cls == "") return "missing";
	if (has_word(cls, "fam_have_hatch") || has_word(cls, "fam_run_100_h") || has_word(cls, "fam_run_90_h"))
		return "hatchling";
	if (has_word(cls, "fam_have") || has_word(cls, "fam_run_100") || has_word(cls, "fam_run_90"))
		return "have";
	if (has_word(cls, "hcperm")) return "have";
	if (has_word(cls, "perm")) {
		if (h1 == "Tattoos") return "outfit";   // has the outfit, tattoo not yet
		return "sc";                           // skill permed in softcore only
	}
	return "missing";   // "", noshrink, fam_run_*_u
}

boolean counts_as_owned(string status) {
	if (status == "have") return true;
	if (status == "sc") return !OPT_HC;
	return false;
}

// ---------------------------------------------------------------- fetch + parse

boolean load_snapshot(string player) {
	string url = "https://api.aventuristo.net/av-snapshot?u="
		+ replace_string(player, " ", "+") + "&noimages=1";
	string page = visit_url(url, false);
	if (page == "") {
		print("No answer from the av-snapshot server.", "red");
		return false;
	}
	if (page.contains_text("not found") && !page.contains_text("<h1")) {
		print("No snapshot found for " + player + " (they need to run av-snapshot.ash once).", "red");
		return false;
	}
	matcher when = create_matcher("taken ([0-9]{4}-[0-9]{2}-[0-9]{2}[^ <]*(?: [0-9:]+)?)", page);
	if (when.find()) SNAP_WHEN = when.group(1);

	// headings, in page order
	int [int] hpos;
	int [int] hlevel;
	string [int] htitle;
	matcher h = create_matcher("<h([12]) id='[^']*'>(.*?)</h[12]>", page);
	int n = 0;
	while (h.find()) {
		hpos[n] = h.start();
		hlevel[n] = h.group(1).to_int();
		htitle[n] = entity_decode(sc_strip(h.group(2)));
		n += 1;
	}
	if (n == 0) {
		print("That page doesn't look like a snapshot.", "red");
		return false;
	}

	// a cell that has no other cell inside it
	matcher c = create_matcher("(?s)<td([^>]*)>((?:(?!<td|</td>).)*+)</td>", page);
	int hi = -1;
	string cur1 = "";
	string cur2 = "";
	int k = 0;
	while (c.find()) {
		int at = c.start();
		while (hi + 1 < n && hpos[hi + 1] < at) {
			hi += 1;
			if (hlevel[hi] == 1) { cur1 = htitle[hi]; cur2 = ""; }
			else cur2 = htitle[hi];
		}
		if (cur1 == "") continue;   // header area before the first section
		string attrs = c.group(1);
		string inner = c.group(2);
		if (inner.contains_text("<h1") || inner.contains_text("<h2") || inner.contains_text("#top"))
			continue;
		inner = replace_all(create_matcher("(?s)<small>.*?</small>", inner), "");

		string text = inner;
		string link = "";
		matcher a = create_matcher("(?s)<a href=\"([^\"]*)\"[^>]*>(.*?)</a>", inner);
		int anchors = 0;
		string links = "";
		while (a.find()) {
			string tail = a.group(1);
			int site = tail.index_of("kingdomofloathing.com/");
			if (site >= 0) tail = tail.substring(site + length("kingdomofloathing.com/"));
			int hash = tail.index_of("#");
			if (hash >= 0) tail = tail.substring(0, hash);
			tail = replace_string(tail, "_", " ");
			if (anchors == 0) { link = tail; text = a.group(2); }
			links = (anchors == 0 ? tail : links + " or " + tail);
			anchors += 1;
		}
		if (anchors > 1) text = links;   // "this or that" cells

		string raw = sc_strip(text);
		int cnt = 1;
		matcher x = create_matcher(" x([0-9]+)$", raw);
		if (x.find()) {
			cnt = x.group(1).to_int();
			raw = sc_trim(raw.substring(0, x.start()));
		}
		if (raw == "") continue;

		string cls = "";
		matcher cm = create_matcher("class=['\"]([^'\"]*)['\"]", attrs);
		if (cm.find()) cls = cm.group(1);

		cell e;
		e.h1 = cur1;
		e.h2 = cur2;
		e.raw = raw;
		e.name = entity_decode(raw);
		e.link = entity_decode(link);
		// skills carry level suffixes and trophies show a description: the link is the real name
		if ((cur1 == "Skills" || cur1 == "Trophies") && e.link != "" && anchors == 1)
			e.name = e.link;
		e.status = status_from_class(cls, cur1);
		e.qty = (e.status == "missing" ? 0 : cnt);
		CELLS[k] = e;
		k += 1;
	}
	return k > 0;
}

// ---------------------------------------------------------------- item lookups

void load_lookups() {
	// Mr. Items: familiar -> packaged item (needs av-snapshot's data file)
	mrrow [int] mr;
	if (file_to_map("av-snapshot-mritems.txt", mr)) {
		foreach id, r in mr {
			if (r.kind != "f") continue;
			familiar f = to_familiar(entity_decode(r.other));
			item it = to_item(entity_decode(r.thing));
			if (it == $item[none]) it = to_item(r.thing);
			if (f != $familiar[none] && it != $item[none]) FAM_BOX[f] = it;
		}
	} else {
		print("av-snapshot-mritems.txt not found in data/; familiars matched by hatchling only.", "gray");
	}
	// every item that teaches a skill (used copies too, for the inventory check)
	foreach it in $items[] {
		string s = string_modifier(it, "Skill");
		if (s != "") SKILL_ITEMS[to_lower_case(s), it] = true;
	}
}

item cell_item(cell e) {
	item it = to_item(e.name);
	if (it == $item[none]) it = to_item(e.raw);
	if (it == $item[none] && e.link != "") it = to_item(e.link);
	return it;
}

// items that give you this cell
boolean [item] sources(cell e) {
	boolean [item] out;
	if (e.h1 == "Skills") {
		string key = to_lower_case(e.name);
		if (SKILL_ITEMS contains key) {
			foreach it in SKILL_ITEMS[key] out[it] = true;
		}
	} else if (e.h1 == "Familiars") {
		familiar f = to_familiar(e.name);
		if (f != $familiar[none]) {
			if (FAM_BOX contains f) out[FAM_BOX[f]] = true;
			if (f.hatchling != $item[none]) out[f.hatchling] = true;
		}
	} else if (e.h1 == "Mr. Items" || e.h1 == "Cool Items" || e.h1 == "Basement") {
		item it = cell_item(e);
		if (it != $item[none]) out[it] = true;
	}
	return out;
}

record src { item it; boolean tradeable; int have; };

// best source: one you hold (inv mode), then tradeable, then cheapest
src pick_source(cell e) {
	src best;
	int bestscore = -1;
	foreach it in sources(e) {
		int have = item_amount(it) + closet_amount(it);
		boolean tr = is_tradeable(it);
		int score = (have > 0 && OPT_INV ? 4 : 0) + (tr ? 2 : 0);
		boolean cheaper = (tr && best.tradeable && historical_price(it) > 0
			&& historical_price(it) < historical_price(best.it));
		if (score > bestscore || (score == bestscore && cheaper)) {
			best.it = it;
			best.tradeable = tr;
			best.have = have;
			bestscore = score;
		}
	}
	return best;
}

int price_of(item it) {
	int p = historical_price(it);
	if (OPT_FRESH && (p <= 0 || historical_age(it) > 7.0)) p = mall_price(it);
	return p;
}

// price column text; sets the sort key through the returned record
record priced { string text; int value; };

priced price_for(src s) {
	priced r;
	r.value = -1;
	if (s.it == $item[none]) { r.text = "-"; return r; }
	if (!s.tradeable) { r.text = "untradeable"; return r; }
	int p = price_of(s.it);
	r.value = p;
	r.text = (p > 0 ? to_string(p, "%,d") : "no price");
	return r;
}

string esc(string s) {
	return replace_string(replace_string(replace_string(s, "&", "&amp;"), "<", "&lt;"), ">", "&gt;");
}

// ---------------------------------------------------------------- section filters

boolean in_section(cell e, string want) {
	string w = to_lower_case(replace_string(want, "_", " "));
	string t1 = to_lower_case(e.h1);
	string t2 = to_lower_case(e.h2);
	switch (w) {
		case "all": return true;
		case "skills": return t1 == "skills";
		case "tattoos": return t1 == "tattoos";
		case "trophies": return t1 == "trophies";
		case "familiars": case "fams": return t1 == "familiars";
		case "mritems": case "mr": case "mr items": case "iotm": return t1 == "mr. items";
		case "basement": return t1 == "basement";
		case "coolitems": case "cool": case "cool items": return t1 == "cool items";
		case "discoveries": return t1 == "discoveries";
		case "consumption": return t1 == "consumption";
	}
	return t2.contains_text(w) || t1.contains_text(w);
}

boolean in_any(cell e, string [int] wants) {
	foreach i, w in wants {
		if (in_section(e, w)) return true;
	}
	return false;
}

string where(cell e) {
	if (e.h2 == "") return e.h1;
	return e.h1 + " / " + e.h2;
}

void print_title(string player) {
	print("Snapshot of " + player + (SNAP_WHEN == "" ? "" : " taken " + SNAP_WHEN), "blue");
}

// ---------------------------------------------------------------- commands

void cmd_summary(string player) {
	int [string] have;
	int [string] total;
	string [int] order;
	foreach i, e in CELLS {
		string w = where(e);
		if (!(total contains w)) order[count(order)] = w;
		total[w] += 1;
		if (counts_as_owned(e.status)) have[w] += 1;
	}
	print_title(player);
	foreach i, w in order {
		int hv = have[w];
		int tt = total[w];
		string colour = (hv == tt ? "green" : (hv == 0 ? "red" : "black"));
		print(w + ": " + hv + " / " + tt, colour);
	}
}

void cmd_has(string player, string what) {
	print_title(player);
	foreach qi, q0 in split_string(what, ",") {
		string q = to_lower_case(sc_trim(q0));
		if (q == "") continue;
		boolean exact = false;
		foreach i, e in CELLS {
			if (to_lower_case(e.name) == q || to_lower_case(e.link) == q) exact = true;
		}
		int found = 0;
		foreach i, e in CELLS {
			string nm = to_lower_case(e.name);
			string ln = to_lower_case(e.link);
			boolean hit = exact ? (nm == q || ln == q) : (nm.contains_text(q) || ln.contains_text(q));
			if (!hit) continue;
			found += 1;
			string msg;
			string colour;
			switch (e.status) {
				case "have": msg = "HAS"; colour = "green"; break;
				case "sc": msg = (OPT_HC ? "SOFTCORE ONLY" : "HAS (softcore perm)"); colour = (OPT_HC ? "orange" : "green"); break;
				case "hatchling": msg = "HATCHLING ONLY"; colour = "orange"; break;
				case "outfit": msg = "HAS OUTFIT, NOT TATTOO"; colour = "orange"; break;
				default: msg = "MISSING"; colour = "red";
			}
			src s = pick_source(e);
			priced pr = price_for(s);
			string extra = (e.qty > 1 ? " x" + e.qty : "");
			string via = (s.it != $item[none] && to_lower_case(s.it.to_string()) != nm ? " via " + s.it : "");
			string mine = (s.it != $item[none] && item_amount(s.it) > 0 ? ", you have " + item_amount(s.it) : "");
			print(msg + ": " + e.name + extra + "  (" + where(e) + ")  price: " + pr.text + via + mine, colour);
		}
		if (found == 0)
			print("'" + sc_trim(q0) + "' isn't on the snapshot page (it only tracks its listed sections).", "gray");
	}
}

record miss { cell e; src s; priced p; };

void cmd_missing(string player, string [int] wants) {
	miss [int] list;
	int k = 0;
	int dropped = 0;
	foreach i, e in CELLS {
		if (!in_any(e, wants)) continue;
		if (counts_as_owned(e.status)) continue;
		miss m;
		m.e = e;
		m.s = pick_source(e);
		if (OPT_BUYABLE && !m.s.tradeable) { dropped += 1; continue; }
		if (OPT_INV && m.s.have <= 0) { dropped += 1; continue; }
		m.p = price_for(m.s);
		list[k] = m;
		k += 1;
	}
	if (OPT_SORTPRICE) sort list by -value.p.value;

	print_title(player);
	string filt = (OPT_BUYABLE ? " buyable" : "") + (OPT_INV ? " in your inventory" : "");
	if (k == 0) {
		print("Nothing missing" + filt + " in those sections.", "green");
		return;
	}

	int cols = 3 + (OPT_INV ? 1 : 0) + (OPT_SORTPRICE ? 1 : 0);
	buffer t;
	t.append("<table border=0 cellpadding=2 cellspacing=0>");
	t.append("<tr><th align=left>Missing</th>");
	if (OPT_SORTPRICE) t.append("<th align=left>Section</th>");
	t.append("<th align=left>Item</th><th align=right>Price</th>");
	if (OPT_INV) t.append("<th align=right>You have</th>");
	t.append("</tr>");

	string last = "";
	int total = 0;
	int untradeable = 0;
	int unpriced = 0;
	foreach i, m in list {
		string w = where(m.e);
		if (w != last && !OPT_SORTPRICE) {
			t.append("<tr><td colspan=" + cols + "><font color=blue><b>" + esc(w) + "</b></font></td></tr>");
			last = w;
		}
		string name = m.e.name;
		if (m.e.status == "hatchling") name += " (has hatchling)";
		if (m.e.status == "sc") name += " (softcore perm)";
		if (m.e.status == "outfit") name += " (has outfit)";
		string via = "";
		if (m.s.it != $item[none] && to_lower_case(m.s.it.to_string()) != to_lower_case(m.e.name))
			via = m.s.it.to_string();
		string colour = (m.p.text == "untradeable" || m.p.text == "-" ? "gray" : "black");
		t.append("<tr><td>" + esc(name) + "</td>");
		if (OPT_SORTPRICE) t.append("<td><font color=gray>" + esc(w) + "</font></td>");
		t.append("<td>" + esc(via) + "</td><td align=right><font color=" + colour + ">" + m.p.text + "</font></td>");
		if (OPT_INV) t.append("<td align=right>" + m.s.have + "</td>");
		t.append("</tr>");
		if (m.p.value > 0) total += m.p.value;
		else if (m.p.text == "untradeable") untradeable += 1;
		else if (m.p.text == "no price") unpriced += 1;
	}
	t.append("</table>");
	print_html(t);

	print("");
	print(k + " missing" + filt + ".", "blue");
	string summary = "Tradeable ones total " + to_string(total, "%,d") + " meat";
	if (unpriced > 0) summary += " (+" + unpriced + " with no price)";
	if (untradeable > 0) summary += "; " + untradeable + " untradeable";
	print(summary + (OPT_FRESH ? "." : ". Stored prices; add 'fresh' to search the mall."), "blue");
	if (dropped > 0)
		print(dropped + " more missing" + (OPT_BUYABLE ? " (not tradeable)" : "") + (OPT_INV ? " (not in your inventory)" : "") + " not shown.", "gray");
}

void show_help() {
	print("snapcheck <player>                            per-section summary");
	print("snapcheck <player> has <thing>[, <thing>...]  owned or not, with price");
	print("snapcheck <player> missing [sections] [buyable] [inv] [hc] [fresh] [sort=price]");
	print("  buyable = tradeable only; inv = only what's in your inventory");
	print("Quote names with spaces: snapcheck \"Sir Dinklege\" missing familiars");
	print("Sections: skills tattoos trophies familiars mritems basement coolitems discoveries consumption all, or part of a sub-heading (crimboku, hobopolis, pocket_familiars)");
	print("Default sections: " + get_property("snapcheck_defaultSections") + " (prop snapcheck_defaultSections)");
}

void main(string args) {
	if (get_property("snapcheck_defaultSections") == "")
		set_property("snapcheck_defaultSections", "coolitems,familiars,skills,mritems");
	args = sc_trim(args);
	if (args == "help" || args == "?") { show_help(); return; }

	// player: quoted, or first word unless that word is a command
	string player = my_name();
	string rest = args;
	if (args.starts_with("\"")) {
		int close = args.index_of("\"", 1);
		if (close < 0) abort("Missing closing quote around the player name.");
		player = args.substring(1, close);
		rest = sc_trim(args.substring(close + 1));
	} else if (args != "") {
		string [int] w = split_string(args, " ");
		string first = to_lower_case(w[0]);
		if (first != "has" && first != "missing") {
			player = w[0];
			rest = sc_trim(args.substring(length(w[0])));
		}
	}

	string cmd = "summary";
	string what = "";
	if (rest != "") {
		string [int] w = split_string(rest, " ");
		cmd = to_lower_case(w[0]);
		what = sc_trim(rest.substring(length(w[0])));
	}
	if (cmd != "summary" && cmd != "has" && cmd != "missing") {
		show_help();
		abort("Unknown command '" + cmd + "'.");
	}
	if (cmd == "has" && what == "") abort("has what? e.g. snapcheck " + player + " has Pocket Professor");

	string [int] wants;
	if (cmd == "missing") {
		foreach i, word in split_string(replace_string(what, ",", " "), " ") {
			string lw = to_lower_case(word);
			if (lw == "") continue;
			if (lw == "buyable") OPT_BUYABLE = true;
			else if (lw == "hc") OPT_HC = true;
			else if (lw == "fresh") OPT_FRESH = true;
			else if (lw == "sort=price") OPT_SORTPRICE = true;
			else if (lw == "inv" || lw == "inventory" || lw == "mine") OPT_INV = true;
			else wants[count(wants)] = word;
		}
		if (count(wants) == 0) {
			foreach i, s in split_string(get_property("snapcheck_defaultSections"), ",") {
				if (sc_trim(s) != "") wants[count(wants)] = sc_trim(s);
			}
		}
	}

	print("Reading av-snapshot for " + player + "...", "olive");
	if (!load_snapshot(player)) return;

	if (cmd == "summary") {
		cmd_summary(player);
		return;
	}
	load_lookups();
	if (cmd == "has") cmd_has(player, what);
	else cmd_missing(player, wants);
}
