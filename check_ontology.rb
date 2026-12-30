#!/usr/bin/env ruby
# frozen_string_literal: true

# Checks the ontology for clerical slips BEFORE it is pushed, and says where
# each one is (class name and line number) so it can be fixed at source.
#
#   ruby check_ontology.rb                         # checks cbgp-application-ontology.owl next to this file
#   ruby check_ontology.rb some-other-file.owl
#   ruby check_ontology.rb --languages en,es,fr    # require more languages (default: en,es)
#   ruby check_ontology.rb --errors-only           # hide warnings
#
# Exit status: 0 = no errors (warnings alone do not fail), 1 = errors found,
# 2 = the file could not be read.
#
# Needs nothing but Ruby itself (standard library only) - no gems, no network,
# no database.
#
# ERRORS - fix these:
#   untagged_label        a label with no language tag (needs xml:lang="en" / "es").
#                         Untagged labels are invisible to the application.
#   empty_label           a blank label
#   missing_language      a class that has labels, but none in English or none in
#                         Spanish
#   form_incomplete       a form (a subclass of cbgp:forms) with no local:form-category,
#                         local:dbname or local:has-fields - it would never be listed
#   ui_text_placeholders  an interface text (a subclass of cbgp:ui-text) whose labels
#                         do not use the same %{names} in every language - the
#                         application would show a raw %{name} to the user
#   ui_text_characters    an interface text containing a back-tick, quote, < > or backslash (they
#                         would break the page the text is printed into)
#   conditional_requirement_incomplete
#                         a conditional requirement (a subclass of cbgp:conditional-requirement)
#                         missing its local:conditional-requirement-field, -when-field or
#                         -when-answer - the application could not apply it
#   conditional_requirement_unknown
#                         a conditional requirement, or a form's local:has-conditional-requirements,
#                         that points at a class that does not exist (typo in a field or answer name)
#   label_companion_unknown
#                         a local:label-companion pointing at a class that does not exist (or at
#                         the field itself) - the extra name would never be shown
#   primary_id_repeatable
#                         a field marked local:is-primary-id true whose local:widget-cardinality is
#                         Multiple - an identifier that decides which record a save overwrites must
#                         hold exactly one value
#   request_form_unknown  a request form (one with local:changes-records-of) whose local:changes-records-of does not
#                         name a form, or whose status field, changed-record field or values set on accept
#                         name a class that does not exist
#   request_form_incomplete
#                         a request form with no local:request-status-field or local:request-changed-record-field,
#                         or one of those fields not among the form's own fields - accepting or rejecting
#                         the request would fail
#   request_states_incomplete
#                         the answers of a request form's status field do not carry local:request-state
#                         "pending", "accepted" and "rejected" exactly once each (or carry another word) -
#                         accepting or rejecting would fail, or a state could never be recognised
#   request_storage_shared
#                         a request form with the same local:dbname as the form whose records it changes -
#                         requests must be kept apart from the records they create or change
#   request_form_unusable a request form that shares no identifier field (local:is-primary-id) with the
#                         form whose records it changes and may not create records: it could never be accepted
#   value_set_on_accept_incomplete
#                         a value set on accept (listed by local:has-values-set-on-accept) with no
#                         local:set-on-accept-field or local:set-on-accept-value, or whose field is not a
#                         field of the form whose records the request changes
#   numbered_field_unknown
#                         a form's local:auto-increment-field that is not one of the form's own fields, or
#                         is set on something that is not a form - the field would never be numbered
#   numbered_field_calculated
#                         a form's local:auto-increment-field that the same form also calculates
#                         (local:has-formulas) - a field is either numbered or calculated, not both
#   trigger_field_unknown a trigger's local:trigger-includes-field that is not a field (a class with
#                         local:method) - the email could not show it
#   trigger_subject_placeholders
#                         a trigger's local:trigger-subject whose %{...} names differ between languages,
#                         or name something other than %{form} or a field the trigger lists with
#                         local:trigger-includes-field - the email would show a raw %{name}
#   untagged_annotation   local:form-category / local:dbname written without
#                         xml:lang="en", unlike every other form. (This is what
#                         once made the European and Private project forms vanish
#                         from the menus.)
#
# WARNINGS - worth a look, do not fail:
#   duplicate_label       two labels in the same language on one class
#   form_without_description
#                         a form (a subclass of cbgp:forms), or the cbgp:forms class itself, with
#                         no rdfs:comment in some required language. That comment is what an AI
#                         agent reads to learn what the form's records ARE (and which words, such
#                         as "employees", mean them) - without it the agent only sees the form's
#                         name. Write one or two sentences, in each language. The FIRST sentence is
#                         what appears in the agent's one-line list of forms, so let it stand alone:
#                         say what the records are and which everyday words mean them ("employees",
#                         "staff"); put the detail after it.
#   user_form_without_trigger
#                         a user-facing form (local:form-category UserFacing) with no
#                         local:has-triggers: nobody is emailed when someone submits it
#   request_form_create_only
#                         a request form that shares no identifier field with the form whose records it changes:
#                         it can only create new records, never update one (fine if that is intended)
#   untagged_comment      an rdfs:comment with no language tag. The application
#                         only shows comments in the user's language, so an
#                         untagged one is NOT shown to users - fine for an editor
#                         note such as "(Deprecated)", but if it is meant as help
#                         text, add xml:lang to it.
require 'rexml/document'
require 'optparse'

module OntologyCheck
  RDF_NS   = 'http://www.w3.org/1999/02/22-rdf-syntax-ns#'
  RDFS_NS  = 'http://www.w3.org/2000/01/rdf-schema#'
  OWL_NS   = 'http://www.w3.org/2002/07/owl#'
  LOCAL_NS = 'urn:local:'
  XML_NS   = 'http://www.w3.org/XML/1998/namespace'
  DEFAULT_LANGUAGES = %w[en es].freeze
  FORM_REQUIRED = { 'form-category' => 'local:form-category', 'dbname' => 'local:dbname',
                    'has-fields' => 'local:has-fields' }.freeze
  TAGGED_BY_CONVENTION = %w[dbname form-category].freeze

  Finding = Struct.new(:severity, :code, :subject, :detail, keyword_init: true) do
    def to_s
      "#{severity.to_s.upcase.ljust(7)} #{code} #{subject}: #{detail}"
    end
  end

  # What one <owl:Class> says, reduced to what the checks need.
  # labels/comments: [{ text:, lang: }]   props: { 'dbname' => [{ text:, lang: }], ... }
  Klass = Struct.new(:name, :labels, :comments, :supers, :props, keyword_init: true)

  # @return [Array<Finding>] errors first, then warnings, each group sorted by class
  def self.check_xml(xml, languages: DEFAULT_LANGUAGES)
    check_classes(parse(xml), languages: languages)
  end

  def self.check_file(path, languages: DEFAULT_LANGUAGES)
    check_xml(File.read(path, encoding: 'UTF-8'), languages: languages)
  end

  def self.errors(findings)
    findings.select { |f| f.severity == :error }
  end

  # { 'ClassName' => line number } so a finding can say where to look.
  def self.line_numbers(path)
    lines = {}
    File.foreach(path, encoding: 'UTF-8').with_index(1) do |line, i|
      m = line.match(%r{<owl:Class rdf:about="[^"]*[#/]([^"#/]+)"})
      lines[m[1]] ||= i if m
    end
    lines
  rescue SystemCallError
    {}
  end

  def self.parse(xml)
    doc = REXML::Document.new(xml)
    classes = []
    doc.root.each_element do |el|
      next unless el.namespace == OWL_NS && el.name == 'Class'

      about = el.attributes.get_attribute_ns(RDF_NS, 'about')&.value
      next if about.nil?

      k = Klass.new(name: fragment(about), labels: [], comments: [], supers: [], props: Hash.new { |h, key| h[key] = [] })
      el.each_element do |child|
        # xml:lang by its prefix: the xml prefix is built into XML, but REXML only knows its
        # namespace if the file happens to declare xmlns:xml (this one does; a valid file
        # without that declaration would otherwise have every label reported as untagged).
        lang = (child.attributes['xml:lang'] || child.attributes.get_attribute_ns(XML_NS, 'lang')&.value).to_s.strip
        entry = { text: child.texts.map(&:value).join, lang: lang.empty? ? nil : lang }
        if child.namespace == RDFS_NS
          case child.name
          when 'label' then k.labels << entry
          when 'comment' then k.comments << entry
          when 'subClassOf'
            res = child.attributes.get_attribute_ns(RDF_NS, 'resource')&.value
            k.supers << fragment(res) if res
          end
        elsif child.namespace == LOCAL_NS
          k.props[child.name] << entry.merge(resource: child.attributes.get_attribute_ns(RDF_NS, 'resource')&.value)
        end
      end
      classes << k
    end
    classes
  end

  def self.check_classes(classes, languages:)
    findings = []

    classes.select { |k| k.supers.include?('forms') }.each do |form|
      FORM_REQUIRED.each do |prop, shown|
        next unless form.props[prop].empty?

        findings << finding(:error, :form_incomplete, form.name, "form has no #{shown} - it would never be listed in a menu")
      end
    end

    classes.select { |k| k.supers.include?('forms') || k.name == 'forms' }.each do |form|
      have = form.comments.filter_map { |c| c[:lang] && !c[:text].strip.empty? ? c[:lang].downcase.split('-').first : nil }
      (languages - have).each do |lang|
        what = form.name == 'forms' ? 'the dataset as a whole' : 'the form'
        findings << finding(:warning, :form_without_description, form.name,
                            "no rdfs:comment in #{lang} describing #{what} - an AI agent would only see its name")
      end
    end

    classes.select { |k| k.supers.include?('forms') }.each do |form|
      next unless fragment_text(form.props['form-category']) == 'UserFacing' && form.props['has-triggers'].empty?

      findings << finding(:warning, :user_form_without_trigger, form.name,
                          'a user-facing form with no local:has-triggers - nobody is emailed when someone submits it')
    end

    findings.concat(check_conditional_requirements(classes))
    findings.concat(check_label_companions(classes))
    findings.concat(check_primary_id_cardinality(classes))
    findings.concat(check_request_forms(classes))
    findings.concat(check_numbered_fields(classes))
    findings.concat(check_trigger_fields(classes))

    classes.each do |k|
      k.labels.each do |l|
        findings << finding(:error, :empty_label, k.name, 'has a blank label') if l[:text].strip.empty?
        next if l[:lang]

        findings << finding(:error, :untagged_label, k.name,
                            "label #{l[:text].inspect} has no language tag (needs xml:lang=\"en\" or \"es\")")
      end

      k.comments.reject { |c| c[:lang] }.each do |c|
        findings << finding(:warning, :untagged_comment, k.name,
                            "comment #{shorten(c[:text])} has no language tag, so it is not shown to users " \
                            '(fine for an editor note; add xml:lang to make it help text)')
      end

      by_lang = k.labels.select { |l| l[:lang] }.group_by { |l| l[:lang].downcase.split('-').first }
      unless k.labels.empty?
        missing = languages - by_lang.keys
        unless missing.empty?
          has = by_lang.keys.sort.join(', ')
          findings << finding(:error, :missing_language, k.name,
                              "has no label in #{missing.join(', ')} (has: #{has.empty? ? 'untagged labels only' : has})")
        end
      end

      by_lang.each do |lang, ls|
        next unless ls.size > 1

        findings << finding(:warning, :duplicate_label, k.name,
                            "has #{ls.size} labels in '#{lang}': #{ls.map { |l| l[:text].inspect }.join(' / ')}")
      end

      if k.supers.include?('ui-text')
        names = by_lang.transform_values { |ls| ls.flat_map { |l| l[:text].scan(/%\{(\w+)\}/).flatten }.sort }
        unless names.values.uniq.size <= 1
          shown = names.map { |lang, ns| "#{lang}: #{ns.empty? ? '(none)' : ns.map { |n| "%{#{n}}" }.join(' ')}" }.join('; ')
          findings << finding(:error, :ui_text_placeholders, k.name,
                              "the %{...} names differ between languages (#{shown}) - keep them identical")
        end
        k.labels.each do |l|
          next unless l[:text] =~ /[`"<>\\]|\$\{/

          findings << finding(:error, :ui_text_characters, k.name,
                              "label #{shorten(l[:text])} contains a character that is not allowed in interface text (` \" < > \\ or ${)")
        end
      end

      TAGGED_BY_CONVENTION.each do |prop|
        k.props[prop].reject { |p| p[:lang] }.each do |p|
          findings << finding(:error, :untagged_annotation, k.name,
                              "local:#{prop} #{p[:text].inspect} has no language tag (the other forms write it with xml:lang=\"en\")")
        end
      end
    end

    findings.sort_by { |f| [f.severity == :error ? 0 : 1, f.code.to_s, f.subject.to_s] }
  end

  CONDITIONAL_PARTS = { 'conditional-requirement-field' => 'the field that becomes required',
                        'conditional-requirement-when-field' => 'the field whose answer decides',
                        'conditional-requirement-when-answer' => 'the answer(s) that make it required' }.freeze

  # A conditional requirement ("this field is required when that field has one
  # of these answers") must name all three parts, and everything it names -
  # and every rule a form lists - must exist, or the rule would silently never
  # apply.
  def self.check_conditional_requirements(classes)
    findings = []
    by_name = classes.to_h { |k| [k.name, k] }

    classes.select { |k| k.supers.include?('conditional-requirement') }.each do |rule|
      CONDITIONAL_PARTS.each do |prop, meaning|
        if rule.props[prop].empty?
          findings << finding(:error, :conditional_requirement_incomplete, rule.name, "has no local:#{prop} (#{meaning})")
        end
        rule.props[prop].each do |p|
          target = fragment(p[:resource])
          next if p[:resource] && by_name.key?(target)

          findings << finding(:error, :conditional_requirement_unknown, rule.name,
                              "local:#{prop} points at #{target.inspect}, which is not a class in the ontology")
        end
      end
    end

    classes.each do |form|
      form.props['has-conditional-requirements'].each do |p|
        target = fragment(p[:resource])
        next if p[:resource] && by_name[target]&.supers&.include?('conditional-requirement')

        findings << finding(:error, :conditional_requirement_unknown, form.name,
                            "local:has-conditional-requirements points at #{target.inspect}, which is not a conditional requirement")
      end
    end
    findings
  end

  # local:label-companion names another field shown with this one when it is
  # used as a cross-reference label (a surname with the first name). It must
  # point at a real class other than itself.
  def self.check_label_companions(classes)
    names = classes.map(&:name)
    classes.flat_map do |k|
      k.props['label-companion'].filter_map do |p|
        target = fragment(p[:resource])
        next if p[:resource] && names.include?(target) && target != k.name

        finding(:error, :label_companion_unknown, k.name,
                "local:label-companion points at #{target.inspect}, which is #{target == k.name ? 'the field itself' : 'not a class in the ontology'}")
      end
    end
  end

  # A field marked local:is-primary-id is the record's external identifier (a DNI,
  # a DOI, a project code): saving a record whose identifier already exists
  # overwrites that record. An identifier cannot sensibly have several values, so
  # such a field must not be repeatable.
  def self.check_primary_id_cardinality(classes)
    classes.filter_map do |k|
      next unless k.props['is-primary-id'].any? { |p| p[:text].strip.downcase == 'true' }
      next unless k.props['widget-cardinality'].any? { |p| p[:text].strip.casecmp('multiple').zero? }

      finding(:error, :primary_id_repeatable, k.name,
              'is a primary id (local:is-primary-id true) but its local:widget-cardinality is Multiple - set it to Single')
    end
  end

  REQUEST_STATES = %w[pending accepted rejected].freeze

  # A request form (local:changes-records-of) is accepted into a record of another form
  # by an administrator. Everything the application needs to do that is
  # declared here, and a slip in any of it only shows when someone presses
  # Accept or Reject, so check it all up front.
  def self.check_request_forms(classes)
    by_name = classes.to_h { |k| [k.name, k] }
    classes.select { |k| k.props['changes-records-of'].any? }.flat_map do |form|
      check_request_form(form, by_name, classes)
    end
  end

  def self.check_request_form(form, by_name, classes)
    findings = []
    changed_form = by_name[fragment(form.props['changes-records-of'].first[:resource])]
    unless changed_form&.supers&.include?('forms')
      return [finding(:error, :request_form_unknown, form.name,
                      "local:changes-records-of points at #{fragment(form.props['changes-records-of'].first[:resource]).inspect}, which is not a form")]
    end

    own_fields = fields_of(form, classes)
    %w[request-status-field request-changed-record-field].each do |prop|
      p = form.props[prop].first
      if p.nil?
        findings << finding(:error, :request_form_incomplete, form.name, "has no local:#{prop}")
        next
      end
      name = fragment(p[:resource])
      if !p[:resource] || !by_name.key?(name)
        findings << finding(:error, :request_form_unknown, form.name, "local:#{prop} points at #{name.inspect}, which is not a class in the ontology")
      elsif !own_fields.include?(name)
        findings << finding(:error, :request_form_incomplete, form.name, "local:#{prop} #{name} is not one of the form's own fields")
      end
    end
    status = by_name[fragment(form.props['request-status-field'].first&.dig(:resource))]
    findings.concat(check_request_states(form, status, classes)) if status

    if fragment_text(form.props['dbname']) == fragment_text(changed_form.props['dbname'])
      findings << finding(:error, :request_storage_shared, form.name,
                          "has the same local:dbname as #{changed_form.name} (#{fragment_text(form.props['dbname']).inspect}) - give requests their own")
    end

    changed_form_fields = fields_of(changed_form, classes)
    identifiers = changed_form_fields.select { |f| by_name[f]&.props&.dig('is-primary-id')&.any? { |p| p[:text].strip.casecmp('true').zero? } }
    if (identifiers & own_fields).empty?
      may_create = form.props['accept-may-create-record'].any? { |p| p[:text].strip.casecmp('true').zero? }
      findings << if may_create
                    finding(:warning, :request_form_create_only, form.name,
                            "shares no identifier field with #{changed_form.name}, so it can only create records, never change one")
                  else
                    finding(:error, :request_form_unusable, form.name,
                            "shares no identifier field with #{changed_form.name} and may not create records, so it could never be accepted")
                  end
    end

    form.props['has-values-set-on-accept'].each do |p|
      findings.concat(check_value_set_on_accept(form, by_name[fragment(p[:resource])], fragment(p[:resource]), changed_form_fields, by_name))
    end
    findings
  end

  # The status field's answers must carry each of the three states once.
  def self.check_request_states(form, status, classes)
    block = fragment(status.props['answer-block'].first&.dig(:resource))
    states = classes.select { |k| k.supers.include?(block) }.flat_map { |k| k.props['request-state'].map { |p| p[:text].strip } }
    return [] if states.sort == REQUEST_STATES.sort

    missing = REQUEST_STATES - states
    extra = states - REQUEST_STATES
    repeated = states.tally.select { |_, n| n > 1 }.keys
    problems = []
    problems << "no answer for #{missing.map(&:inspect).join(', ')}" unless missing.empty?
    problems << "unknown #{extra.map(&:inspect).join(', ')}" unless extra.empty?
    problems << "more than one answer for #{repeated.map(&:inspect).join(', ')}" unless repeated.empty?
    [finding(:error, :request_states_incomplete, form.name,
             "the answers of #{status.name} (local:request-state): #{problems.join('; ')} - each of #{REQUEST_STATES.join(', ')} is needed once")]
  end

  def self.check_value_set_on_accept(form, setting, name, changed_form_fields, by_name)
    unless setting&.supers&.include?('value-set-on-accept')
      return [finding(:error, :request_form_unknown, form.name, "local:has-values-set-on-accept points at #{name.inspect}, which is not a value-set-on-accept")]
    end

    field = setting.props['set-on-accept-field'].first
    value = setting.props['set-on-accept-value'].first
    return [finding(:error, :value_set_on_accept_incomplete, name, 'has no local:set-on-accept-field')] unless field
    return [finding(:error, :value_set_on_accept_incomplete, name, 'has no local:set-on-accept-value')] unless value

    field_name = fragment(field[:resource])
    unless changed_form_fields.include?(field_name)
      return [finding(:error, :value_set_on_accept_incomplete, name, "local:set-on-accept-field #{field_name.inspect} is not a field of the form whose records the request changes")]
    end
    if value[:resource] && !by_name.key?(fragment(value[:resource]))
      return [finding(:error, :request_form_unknown, name, "local:set-on-accept-value points at #{fragment(value[:resource]).inspect}, which is not a class in the ontology")]
    end

    []
  end

  # local:auto-increment-field: the form gives that field the next number when a
  # record is first saved. It must be one of the form's own fields, and not
  # one the form also calculates (the two would fight over the value).
  def self.check_numbered_fields(classes)
    by_name = classes.to_h { |k| [k.name, k] }
    classes.select { |k| k.props['auto-increment-field'].any? }.flat_map do |form|
      unless form.supers.include?('forms')
        next [finding(:error, :numbered_field_unknown, form.name, 'has local:auto-increment-field but is not a form')]
      end

      own_fields = fields_of(form, classes)
      calculated = form.props['has-formulas'].flat_map do |p|
        by_name[fragment(p[:resource])]&.props&.dig('formula-for-field')&.map { |f| fragment(f[:resource]) } || []
      end
      form.props['auto-increment-field'].filter_map do |p|
        name = fragment(p[:resource])
        if !p[:resource] || !own_fields.include?(name)
          finding(:error, :numbered_field_unknown, form.name, "local:auto-increment-field #{name.inspect} is not one of the form's own fields")
        elsif calculated.include?(name)
          finding(:error, :numbered_field_calculated, form.name,
                  "local:auto-increment-field #{name} is also calculated by the form (local:has-formulas) - choose one")
        end
      end
    end
  end

  # local:trigger-includes-field: a field whose value the trigger's email
  # lists. It must be a field (a class with local:method).
  def self.check_trigger_fields(classes)
    by_name = classes.to_h { |k| [k.name, k] }
    classes.flat_map do |trigger|
      unknown = trigger.props['trigger-includes-field'].filter_map do |p|
        name = fragment(p[:resource])
        next if p[:resource] && by_name[name]&.props&.dig('method')&.any?

        finding(:error, :trigger_field_unknown, trigger.name,
                "local:trigger-includes-field points at #{name.inspect}, which is not a field (a class with local:method)")
      end
      unknown + check_trigger_subject(trigger)
    end
  end

  # local:trigger-subject: one subject line per language. Its %{...} names
  # must agree across languages, and each must be %{form} or a field the
  # trigger lists, since only those have a value when the email is sent.
  def self.check_trigger_subject(trigger)
    subjects = trigger.props['trigger-subject']
    return [] if subjects.empty?

    allowed = ['form'] + trigger.props['trigger-includes-field'].map { |p| fragment(p[:resource]) }
    names = subjects.to_h { |p| [p[:lang] || '(untagged)', p[:text].scan(/%\{(\w+)\}/).flatten.sort] }
    problems = []
    if names.values.uniq.size > 1
      problems << "the %{...} names differ between languages (#{names.map { |l, n| "#{l}: #{n.join(' ')}" }.join('; ')})"
    end
    stray = names.values.flatten.uniq - allowed
    problems << "#{stray.map { |n| "%{#{n}}" }.join(', ')} is not %{form} or a field listed with local:trigger-includes-field" unless stray.empty?
    problems.map { |pr| finding(:error, :trigger_subject_placeholders, trigger.name, "local:trigger-subject: #{pr}") }
  end

  # The fields of a form: the classes placed (rdfs:subClassOf) in one of its
  # local:has-fields groups.
  def self.fields_of(form, classes)
    groups = form.props['has-fields'].map { |p| fragment(p[:resource]) }
    classes.select { |k| (k.supers & groups).any? }.map(&:name)
  end

  def self.fragment_text(entries)
    entries.first&.dig(:text).to_s.strip
  end

  def self.fragment(uri)
    uri.to_s.split(/[#\/]/).last
  end

  def self.finding(severity, code, subject, detail)
    Finding.new(severity: severity, code: code, subject: subject, detail: detail)
  end

  def self.shorten(text, max = 60)
    t = text.to_s.strip
    (t.length > max ? "#{t[0, max]}..." : t).inspect
  end

  # ------------------------------------------------------------------ CLI
  def self.run(argv)
    options = { languages: DEFAULT_LANGUAGES, errors_only: false }
    OptionParser.new do |o|
      o.banner = 'Usage: ruby check_ontology.rb [options] [ontology.owl]'
      o.on('--languages LIST', 'languages every labelled class needs (default en,es)') { |v| options[:languages] = v.split(',').map(&:strip) }
      o.on('--errors-only', 'do not print warnings') { options[:errors_only] = true }
    end.parse!(argv)

    path = argv[0] || File.join(__dir__, 'cbgp-application-ontology.owl')
    unless File.file?(path)
      warn "Cannot read #{path}"
      return 2
    end

    findings = check_file(path, languages: options[:languages])
    lines = line_numbers(path)
    errors = errors(findings)
    class_count = File.read(path, encoding: 'UTF-8').scan('<owl:Class rdf:about=').size

    puts "Checked #{path}"
    puts "  #{class_count} classes, #{errors.size} error(s), #{findings.size - errors.size} warning(s)"
    puts

    (options[:errors_only] ? errors : findings).group_by(&:code).each do |code, group|
      puts "#{group.first.severity.to_s.upcase}: #{code} (#{group.size})"
      group.each { |f| puts format('  %-10s %-52s %s', lines[f.subject] ? "line #{lines[f.subject]}" : 'line ?', f.subject, f.detail) }
      puts
    end

    puts errors.empty? ? 'OK - no errors.' : "FAILED - #{errors.size} error(s) to fix in the ontology."
    errors.empty? ? 0 : 1
  end
end

exit(OntologyCheck.run(ARGV)) if $PROGRAM_NAME == __FILE__
