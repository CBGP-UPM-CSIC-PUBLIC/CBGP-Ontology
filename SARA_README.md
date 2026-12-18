# Sara — how to check your ontology edits before you push

Written for Sara, who edits this ontology (in Protégé or by hand) and does not work in the CBGP-Databases folder.

## The one thing to know

There is a small checker in this folder, **`check_ontology.rb`**. Run it after you
edit the ontology and **before you commit/push**. It reads
`cbgp-application-ontology.owl` and tells you about the small slips that are easy
to make and hard to spot afterwards — mainly **a label with no language tag**,
or **a class that has an English label but no Spanish one**.

Those slips don't give an error in the application. Things just quietly go
missing. (This is how the *European* and *Private* research project forms
once disappeared from the menus: their category was written without a language
tag.) The checker finds them in a second and tells you the **line number**.

## How to run it

You need Ruby (check with `ruby -v` in a terminal). Nothing else to install.

1. Open a terminal in this folder (`CBGP-Ontology`).
2. Run:

   ```
   ruby check_ontology.rb
   ```

3. Read the last line:
   - **`OK - no errors.`** — you're fine to commit and push.
   - **`FAILED - N error(s) to fix in the ontology.`** — fix them (below), save, and run it again.

*(If you don't have Ruby, tell Mark — it is only needed for this check.)*

## What the output looks like

```
Checked .../cbgp-application-ontology.owl
  611 classes, 2 error(s), 21 warning(s)

ERROR: untagged_label (1)
  line 3120  member_start_date    label "Start date" has no language tag (needs xml:lang="en" or "es")

ERROR: missing_language (1)
  line 5410  project_foo         has no label in es (has: en)

FAILED - 2 error(s) to fix in the ontology.
```

Each line gives the **line number**, the **class name**, and what's wrong. Open
`cbgp-application-ontology.owl`, go to that line, fix it, save.

## What each error means and how to fix it

| It says | What's wrong | Fix |
|---|---|---|
| `untagged_label` | A label has no language | In Protégé: edit the label annotation and fill in the **Lang** box (`en` or `es`). In the file: add `xml:lang="en"` / `xml:lang="es"` to the `<rdfs:label>` |
| `missing_language` | The class has labels but none in English, or none in Spanish | Add the missing label |
| `empty_label` | A label is blank | Fill it in, or delete it |
| `form_incomplete` | A form (a subclass of `forms`) is missing `form-category`, `dbname` or `has-fields` — it would never appear in a menu | Add the missing property, copying a similar form |
| `ui_text_placeholders` | An interface text (a subclass of `ui-text`) uses different `%{...}` names in English and Spanish | The `%{target}`-style words are filled in by the application: write them identically in both languages (only translate the words around them) |
| `ui_text_characters` | An interface text contains a back-tick, a double quote, `<`, `>`, a backslash or `${` | Remove it (use « » or typographic quotes instead) |
| `conditional_requirement_incomplete` | A conditional requirement (a rule such as "start date is required when status is Awarded") is missing its `conditional-requirement-field`, `-when-field` or `-when-answer` | Add the missing part, copying a similar rule |
| `conditional_requirement_unknown` | A conditional requirement, or a form's `has-conditional-requirements`, points at a class that does not exist — usually a typo in a field or answer name | Correct the name |
| `label_companion_unknown` | A `label-companion` (the extra field shown after a cross-reference label, e.g. the first name after the surname) points at a class that does not exist, or at the field itself | Correct the name |
| `primary_id_repeatable` | A field marked `is-primary-id true` has `widget-cardinality` **Multiple**. An identifier decides which record a save overwrites, so it must hold exactly one value | Set `widget-cardinality` to **Single** (or, if the field is not really an identifier, set `is-primary-id` to false) |
| `request_form_unknown` | A request form (a form with `applies-to`, such as the member Alta/Cambio/Baja) names something that does not exist: its `applies-to` is not a form, or its status field, target field, apply setting or fixed value is not a class — usually a typo | Correct the name |
| `request_form_incomplete` | A request form has no `request-status-field` or `request-target-field`, or that field is not in the form's own field group | Add the missing property, or put the field in the form's field group (`subClassOf`), copying the member request forms |
| `request_states_incomplete` | The answers of a request form's status field do not carry `request-state` **pending**, **applied** and **rejected** exactly once each | Give each of the three answers its `request-state` word (these three words are fixed; the labels can say anything) |
| `request_storage_shared` | A request form has the same `dbname` as the form it applies to | Give the request forms their own `dbname` (the member requests use `memberrequest`) |
| `request_form_unusable` | A request form has no identifier field (`is-primary-id`, e.g. the DNI) in common with the form it applies to, and may not create records, so it could never be applied | Put the target's identifier field in the request form's field group |
| `apply_setting_incomplete` | A fixed value written on apply (an `apply-setting`) has no `apply-sets-field` or `apply-sets-value`, or its field is not a field of the form the request applies to | Add the missing part, or correct the field |
| `numbered_field_unknown` | A form's `numbers-field` (the field the form numbers automatically, e.g. the CBGP ID on the Alta form) is not in the form's own field group, or `numbers-field` is on something that is not a form | Correct the name, or put the field in the form's field group (`subClassOf`) |
| `numbered_field_calculated` | A form both numbers a field (`numbers-field`) and calculates it (`has-formulas`) | Keep one of the two |
| `trigger_field_unknown` | A trigger's `trigger-includes-field` (a field whose value the email lists) is not a field (a class with `method`), or does not exist | Correct the name |
| `trigger_subject_placeholders` | A trigger's `trigger-subject` (its email's subject line) uses different `%{...}` names in English and Spanish, or names something other than `%{form}` or a field listed with `trigger-includes-field` | Write the same `%{...}` names in both languages, and list the field with `trigger-includes-field` |
| `untagged_annotation` | A form's `form-category` or `dbname` has no language tag (the other forms have `xml:lang="en"`) | Add `xml:lang="en"` |

**Warnings** don't stop you; they're just worth a look:

- `duplicate_label` — two labels in the same language on one class. Probably one is a leftover.
- `request_form_create_only` — a request form has no identifier field in common with the form it
  applies to, so it can only create new records, never update one. Fine if that is what it is for.
- `user_form_without_trigger` — a user-facing form (`form-category` UserFacing) has no
  `has-triggers`, so nobody gets an email when someone submits it. Give it a trigger (see the
  project announcement form, `userproject`).
- `untagged_comment` — a comment with no language. **This is normally fine.** The
  application only shows comments in the user's language, so an untagged comment
  is *not shown to users* — right for editor notes such as "(Deprecated)" or
  "NOT IN LAURA'S EXCEL". If you *do* want a comment to appear as help text for
  users, give it a language tag. (There are 21 of these at the moment, all deliberate-looking notes.)

## Options

```
ruby check_ontology.rb --errors-only          # hide the warnings
ruby check_ontology.rb --languages en,es,fr   # also require French labels, say
ruby check_ontology.rb some-other-file.owl    # check a different file
```

To check the checker itself: `ruby test_check_ontology.rb` (should say `0 failures, 0 errors`).

## Recent changes made in the ontology (so nothing surprises you)

Made on the Funding Commitments work — all of them are already in the file:

- **New form: "Funding Commitment"** (what share of a member's salary a project pays, and for what dates), with its own fields `commitment_member`, `commitment_project`, `commitment_percentage`, `commitment_start_date`, `commitment_end_date`, `commitment_notes`. Also new "panel" definitions (`member_commitments_panel`, `project_commitments_panel`, `commitment_siblings_panel`) that make the member, project and commitment pages list the related commitments and warn when a person's total isn't 100%.
- **`member_projects` removed** from the Member form (it is now worked out from the commitments).
- **Person fields now store the DNI/NIE/PAS instead of the ORCID** (not everyone has an ORCID) and are renamed: `project_pi_orcid` → `project_pi_nie`, `project_main_copi_orcid` → `project_main_copi_nie`, `beneficiary_orcid` → `beneficiary_nie`, `personnel_project_responsible_pi_orcid` → `personnel_project_responsible_pi_nie`. `project_dni_nie_pas` now also looks up a member by surname. (`publication_cbgp_authors` stays on ORCID on purpose.)
- **`project_application_code` is now `project_application_url` ("Application URL")** and must be a full web address (`http://` or `https://`); the call identifier on its own is rejected. It is required on all project forms, **including the user-facing one**.
- **Two new widget types** used by the above: `number` and `url`.
- **European and Private research project forms** now have `xml:lang="en"` on their `form-category` and `dbname` (they were missing from the menus without it).
- **New: interface texts (`ui-text`).** The small hints and captions the application prints around the data (for example "Type at least 2 characters to search…", the "remove" / "Add another" buttons, the search-form placeholders) are now ontology classes too, so they can be translated and corrected here: 15 subclasses of `ui-text`, each with an English and a Spanish `rdfs:label`, and a comment saying where it appears and which `%{...}` words it may contain. Edit the **labels**; **do not rename the classes** (the application finds each text by its class name). After editing, run the checker, and ask Mark to refresh the application. The Spanish is a first draft - please correct it. More of the application's text will move here over time.
- **Automatic numbering (December 2026).** The Alta request form now has `numbers-field member_cbgp_id`: when a member's Alta request is sent, the application gives it the next CBGP ID (the highest one ever stored, plus one), and the field is read-only on that form. The admin Member form still lets the CBGP ID be typed. To number a field on another form, add `numbers-field` to that form; the field must be in the form's field group.
- **Photo-ID email (December 2026).** The answer `active` (member status) has a new trigger, `member_active_photo_trigger`: when a member becomes Active, it emails whoever is set as `photo_id_scheduler` on the server. Its `trigger-includes-field` lines say which of the member's fields the email lists (name, surnames, group, CBGP ID); add or remove lines to change that. A new interface text, `ui_entry_number_assigned`, is the placeholder shown in a numbered field before the form is sent.
- **Email subjects and the CBGP ID (December 2026).** Each trigger can now give its email a subject line, `trigger-subject`, in English and Spanish (the server adds a prefix such as `[CBGP]` in front). It may use `%{form}` and `%{field}` placeholders for fields the trigger lists. **The ontology is public: never write anyone's name, email address or other personal data into a trigger's text** — use the placeholders, which are filled in when the email is sent. Three new interface texts (`ui_email_*`) are the rest of the email's wording. The **Member** form now also numbers the CBGP ID (`numbers-field`), so the CBGP ID is never typed by hand any more; the old help text on `member_cbgp_id` was removed.
- **Every email now comes from a trigger (December 2026).** The project announcement form
  (`userproject`) used to email a fixed address set on the server, because it had no trigger. It now
  has one, `userproject_new_submission_trigger` (recipient key `new_project_reviewer`), which lists
  the form's fields in the email. So every email the application sends is declared the same way, in
  the ontology. A user-facing form without a trigger now gets a warning from `check_ontology.rb`.
- **Reminder:** if you rename or delete a field, tell Mark — the application and its tests refer to fields by name.

### Form names corrected (December 2026)

Labels only, no identifiers changed (records point at identifiers, so nothing stored is affected):
`userproject` is now "Project Application" / "Solicitud de proyecto" (it was "User Project" in
both languages); `personnel_project` in Spanish is "Proyecto de Personal" (was "Proyecto
Personal", which reads as "personal project"); "Commision" -> "Commission" in seven English labels;
"Investigacion" -> "Investigación". The identifier `public_european_commision` keeps its spelling on
purpose. If you prefer another Spanish name for the personnel form (e.g. "Ayuda de contratación"),
change the label: nothing else depends on it.
