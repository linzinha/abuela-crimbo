script "dnotc.ash";

// Send items to someone in a DNOTC Box (can't be opened until Dec 25) plus a few
// cheap festive fillers. mafia's own send/gift commands can't pick this box, so this
// posts the gift form itself.
//
//   dnotc <items> to <player> [|| message]
//   dnotc 1 Pocket Professor memory chip, 2 pocket wish to Sir Dinklege || Merry Crimbo!
//   dnotc 1 spice melange to Sir Dinklege nofill        (no fillers)
//   dnotc 1 spice melange to Sir Dinklege dry           (show what it would send)
//
// Props:
//   dnotc_filler      festive filler list (default below)
//   dnotc_fillerCount how many different fillers (default 4)
//   dnotc_fillerMax   most it will pay per filler (default 300)
//   dnotc_package     box number, only if reading it off the gift page fails
//
// The box costs 10,000 meat and holds up to 11 kinds of items.

string DEFAULT_FILLER = "candy cane, eggnog, fruitcake, gingerbread bugbear, Crimbo fudge, "
	+ "Crimbo peppermint bark, Crimbo candied pecan";

string sc_trim(string s) {
	return replace_all(create_matcher("^\\s+|\\s+$", s), "");
}

string prop(string name, string def) {
	string v = get_property(name);
	return (v == "" ? def : v);
}

int find_package() {
	string forced = get_property("dnotc_package");
	if (forced != "") return forced.to_int();
	string page = visit_url("town_sendgift.php");
	matcher m = create_matcher("<input[^>]*whichpackage[^>]*>", page);
	int [int] starts;
	int [int] ends;
	string [int] tags;
	int n = 0;
	while (m.find()) {
		starts[n] = m.start();
		ends[n] = m.end();
		tags[n] = m.group(0);
		n += 1;
	}
	int i = 0;
	while (i < n) {
		int stop = (i + 1 < n ? starts[i + 1] : min(length(page), ends[i] + 500));
		string label = to_lower_case(page.substring(ends[i], stop));
		if (label.contains_text("dnotc") || label.contains_text("do not open")) {
			matcher v = create_matcher("value=[\"']?([0-9]+)", tags[i]);
			if (v.find()) return v.group(1).to_int();
		}
		i += 1;
	}
	return 0;
}

void main(string args) {
	boolean dry = false;
	boolean nofill = false;
	string message = "Merry Crimbo!";

	int bars = args.index_of("||");
	if (bars >= 0) {
		message = sc_trim(args.substring(bars + 2));
		args = args.substring(0, bars);
	}
	message = replace_string(message, "&", "and");
	args = sc_trim(args);
	if (args.ends_with(" dry")) { dry = true; args = sc_trim(args.substring(0, length(args) - 4)); }
	if (args.ends_with(" nofill")) { nofill = true; args = sc_trim(args.substring(0, length(args) - 7)); }
	if (args.ends_with(" dry")) { dry = true; args = sc_trim(args.substring(0, length(args) - 4)); }

	matcher tm = create_matcher("(?i)^(.*)\\s+to\\s+(.+)$", args);
	if (!tm.find()) abort("Usage: dnotc <qty item>, <qty item> to <player> [nofill] [dry] [|| message]");
	string itemlist = tm.group(1);
	string player = sc_trim(tm.group(2));

	int [item] send;
	foreach i, part in split_string(itemlist, ",") {
		string p = sc_trim(part);
		if (p == "") continue;
		int qty = 1;
		matcher q = create_matcher("^([0-9]+)\\s+(.+)$", p);
		if (q.find()) { qty = q.group(1).to_int(); p = q.group(2); }
		item it = to_item(p);
		if (it == $item[none]) abort("Unknown item: " + p);
		if (!is_tradeable(it) && !is_giftable(it)) abort(it + " can't be sent.");
		if (item_amount(it) < qty) abort("You only have " + item_amount(it) + " " + it + " in inventory.");
		send[it] += qty;
	}
	if (count(send) == 0) abort("Nothing to send.");

	if (!nofill) {
		int want = prop("dnotc_fillerCount", "4").to_int();
		int maxp = prop("dnotc_fillerMax", "300").to_int();
		item [int] pool;
		foreach i, nm in split_string(prop("dnotc_filler", DEFAULT_FILLER), ",") {
			item it = to_item(sc_trim(nm));
			if (it != $item[none] && !(send contains it)) pool[count(pool)] = it;
		}
		// shuffle so each gift gets a different mix
		int k = count(pool) - 1;
		while (k >= 1) {
			int j = random(k + 1);
			item tmp = pool[k]; pool[k] = pool[j]; pool[j] = tmp;
			k -= 1;
		}
		int added = 0;
		foreach i, it in pool {
			if (added >= want || count(send) >= 11) break;
			if (item_amount(it) < 1) {
				if (dry) { print("Would buy 1 " + it + " (max " + maxp + ")", "gray"); }
				else if (buy(1, it, maxp) < 1) continue;
			}
			send[it] += 1;
			added += 1;
		}
	}
	if (count(send) > 11) abort("A DNOTC Box holds 11 kinds of items; you have " + count(send) + ".");

	int pkg = find_package();
	if (pkg <= 0)
		abort("Couldn't find the DNOTC Box on the gift page. Check it's offered today, then set dnotc_package to its radio value.");
	if (my_meat() < 10000) abort("The box costs 10,000 meat.");

	string id = get_player_id(player);
	if (id == "" || id == player) abort("Couldn't find player " + player + ".");

	string url = "town_sendgift.php?action=Yep.&pwd=" + my_hash() + "&towho=" + id
		+ "&whichpackage=" + pkg + "&fromwhere=0&sendmeat=0"
		+ "&note=" + message + "&insidenote=" + message;
	int n = 1;
	print("DNOTC Box (package " + pkg + ") to " + player + " (#" + id + "): " + message, "blue");
	foreach it, qty in send {
		url += "&whichitem" + n + "=" + to_int(it) + "&howmany" + n + "=" + qty;
		print("  " + qty + " " + it);
		n += 1;
	}
	if (dry) { print("Dry run, nothing sent.", "olive"); return; }

	string resp = visit_url(url, true);
	if (resp.contains_text("Package sent.")) {
		print("Sent.", "green");
	} else {
		matcher err = create_matcher("<td>([^<]{5,200})</td>", resp);
		print("KoL didn't confirm the gift" + (err.find() ? ": " + err.group(1) : "") + ".", "red");
	}
	cli_execute("refresh inv");
}
