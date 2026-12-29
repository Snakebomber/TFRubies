# encoding: UTF-8
#
# houtstaat.rb - Excel timber list ("houtstaat") written directly as .xlsx
#
# Custom addition, not part of Clark Bremer's TF Extensions. It lives in its own
# file so that upstream updates can be merged with (almost) no conflicts.
#
# Creates one .xlsx with four sheets, without Excel, templates or macros:
#   Houtstaat   - grid: tags (rows) x cross-sections (columns), listing timber labels
#   Bestelstaat - order list: per cross-section "quantity X length m"
#   Data        - one row per visible timber (+ totals and prices)
#   Instellingen - prices of this SketchUp file (prices.rb) + length settings
#
# Everything that can be is a formula, so edits in Data/Prijzen flow through to
# the other sheets. Formulas are stored in Excel's invariant (English) syntax and
# show in the user's Excel language (SUM / SOM). Which tags and cross-sections
# get a row/column is fixed at export time.
require 'sketchup.rb'
Sketchup.require File.join(File.dirname(__FILE__), "xlsx_writer")
Sketchup.require File.join(File.dirname(__FILE__), "prices")

module CB_TF
  module Houtstaat
    F = CB_TF::Xlsx::Formula unless defined?(F)

    HEADER_FILL = 'D9D9D9'.freeze
    ORDER_FILL  = 'C2C2C2'.freeze
    FIRST_ROW   = 5 # first timber row on the Data sheet

    # Data sheet columns
    COL = { nr: 1, label: 2, tag: 3, section: 4, length: 5, m3: 6, calc_length: 7,
            calc_m3: 8, qty: 9, width: 10, depth: 11, name: 12, abbrev: 13 }.freeze

    Row = Struct.new(:name, :tag, :w, :d, :l) unless defined?(Row) # w, d, l in mm

    # Texts in the SketchUp dialogs and in the workbook.
    STRINGS = {
      'en' => {
        menu:         'Timber list (Excel)...',
        menu_language: 'Timber list: Excel language...',
        lang_title:   'Timber list - Excel language',
        lang_prompt:  'Language of sheets and labels',
        lang_auto:    'Automatic (same as SketchUp)',
        save_title:   'Save timber list',
        collecting:   'Measuring timbers: %d / %d',
        writing:      'Writing Excel file...',
        file_in_use:  "Could not write the file (is it open in Excel?).\nClose it and export again.",
        saved:        "Timber list saved:\n%s\n\nOpen it now?",
        no_timbers:   'No visible timbers (components) found.',
        error:        'Error creating timber list:',
        undo:         'Timber list',
        sheet_grid:   'Timber list',
        sheet_order:  'Order list',
        sheet_data:   'Data',
        sheet_prices: 'Settings',
        grid_title:   'Timber list: ',
        order_title:  'Order: ',
        detail_list:  'detail list',
        headers:      ['#', 'Label', 'tag', 'section', 'normal length', 'normal m3', 'calculated length',
                       'calculated m3', 'QTY', 'width', 'depth', 'timber name', 'name abbreviation'],
        total:        'Total',
        wood:         'Wood',
        joints:       'Joints',
        placement:    'Placement',
        wood_joints:  'Total joints + wood',
        euro:         'Euro',
        prices_title: 'Prices for this file',
        length_title: 'Timber length',
        extra_label:  'Minimum extra length (m)',
        step_label:   'Round up to (m)',
        round_label:  'Round up (1 = yes, 0 = no)',
        prices_note:  'Changing a value here updates the other sheets.'
      },
      'nl' => {
        menu:         'Houtstaat (Excel)...',
        menu_language: 'Houtstaat: Excel taal...',
        lang_title:   'Houtstaat - Excel taal',
        lang_prompt:  'Taal van tabbladen en teksten',
        lang_auto:    'Automatisch (zoals SketchUp)',
        save_title:   'Houtstaat opslaan',
        collecting:   'Balken opmeten: %d / %d',
        writing:      'Excel bestand schrijven...',
        file_in_use:  "Kan het bestand niet schrijven (is het open in Excel?).\nSluit het en exporteer opnieuw.",
        saved:        "Houtstaat opgeslagen:\n%s\n\nNu openen?",
        no_timbers:   'Geen zichtbare balken (componenten) gevonden.',
        error:        'Fout bij maken van de houtstaat:',
        undo:         'Houtstaat',
        sheet_grid:   'Houtstaat',
        sheet_order:  'Bestelstaat',
        sheet_data:   'Data',
        sheet_prices: 'Instellingen',
        grid_title:   'Houtstaat: ',
        order_title:  'Bestelling: ',
        detail_list:  'detail Lijst',
        headers:      ['#', 'Naam voor houtstaat', 'layer', 'combinaties', 'normale lengte', 'normale m3',
                       'berekende lengte', 'berekende m3', 'QTY', 'balk breedte', 'balk dikte',
                       'balknaam', 'Balknaam afkorting'],
        total:        'Totaal',
        wood:         'Hout',
        joints:       'Kappen',
        placement:    'Plaatsen',
        wood_joints:  'Totaal kappen + hout',
        euro:         'Euro',
        prices_title: 'Prijzen voor dit bestand',
        length_title: 'Lengte balken',
        extra_label:  'Minimum extra lengte (m)',
        step_label:   'Afronden naar boven op (m)',
        round_label:  'Afronden (1 = ja, 0 = nee)',
        prices_note:  'Een waarde hier aanpassen past de andere tabbladen aan.'
      }
    }.freeze

    # Dialog texts: SketchUp's language.
    def self.t(key, lang = CB_TF::Prices.language)
      (STRINGS[lang] || STRINGS['en'])[key] || STRINGS['en'][key]
    end

    # Workbook texts: the chosen Excel export language.
    def self.x(key)
      t(key, excel_language)
    end

    # ---------------------------------------------------------------
    # Excel export language ('auto' = same as SketchUp)
    # ---------------------------------------------------------------
    PREF = 'TF_Houtstaat'.freeze
    LANGUAGES = { 'auto' => nil, 'nl' => 'Nederlands', 'en' => 'English' }.freeze

    def self.excel_language
      lang = Sketchup.read_default(PREF, 'excel_language', 'auto').to_s
      STRINGS.key?(lang) ? lang : CB_TF::Prices.language
    end

    def self.choose_excel_language
      names = LANGUAGES.map { |_code, name| name || t(:lang_auto) }
      current = Sketchup.read_default(PREF, 'excel_language', 'auto').to_s
      current_name = names[LANGUAGES.keys.index(current) || 0]
      input = UI.inputbox([t(:lang_prompt)], [current_name], [names.join('|')], t(:lang_title))
      return unless input

      Sketchup.write_default(PREF, 'excel_language', LANGUAGES.keys[names.index(input[0]) || 0])
    end

    def self.add_menu_items(menu)
      menu.add_item(t(:menu)) { CB_TF::Houtstaat.export }
      menu.add_item(t(:menu_language)) { CB_TF::Houtstaat.choose_excel_language }
    end

    # ---------------------------------------------------------------
    # Export
    # ---------------------------------------------------------------
    def self.export
      model = Sketchup.active_model
      # No prices in this file yet: ask first (cancel = no export).
      return unless CB_TF::Prices.set?(model) || CB_TF::Prices.edit(model)

      dir       = model.path.empty? ? '' : File.dirname(model.path)
      base_name = model.path.empty? ? 'houtstaat' : File.basename(model.path, '.*')
      out_file  = UI.savepanel(t(:save_title), dir, base_name + '.xlsx')
      return unless out_file

      out_file = File.join(File.dirname(out_file), File.basename(out_file, '.*') + '.xlsx')

      rows = collect_rows(model)
      if rows.empty?
        UI.messagebox(t(:no_timbers))
        return
      end

      Sketchup.status_text = t(:writing)
      book = build_workbook(model, rows)
      begin
        book.save(out_file)
      rescue SystemCallError
        UI.messagebox(t(:file_in_use))
        return
      end
      Sketchup.status_text = ''

      if UI.messagebox(format(t(:saved), out_file), MB_YESNO) == IDYES
        UI.openURL('file:///' + out_file.tr('\\', '/').gsub(' ', '%20'))
      end
    rescue Exception => e
      warn "TF Extensions: Houtstaat: #{e.class}: #{e.message}\n#{e.backtrace&.first(8)&.join("\n")}"
      UI.messagebox("#{t(:error)}\n#{e.message}")
    end

    # ---------------------------------------------------------------
    # Collect timbers
    # ---------------------------------------------------------------

    # TF settings were stored as 0/1 in older versions and true/false now.
    def self.setting_on?(key, default = false)
      v = Sketchup.read_default('TF', key, default)
      v == true || v.to_s == '1' || v.to_s == 'true'
    end

    # Length settings, from Clark's Configure window (Extensions > Timber Framing > Configure):
    #   extra - "Minimum Extra Timber Length": cm when Metric, inches when English; as metres
    #   step  - "Houtstaat (Excel) only - Round Up Length To (cm)", as metres
    #   round - "Round Up Dimensions on Timber list?"
    LengthSettings = Struct.new(:extra, :step, :round) unless defined?(LengthSettings)

    def self.length_settings
      raw   = Sketchup.read_default('TF', 'min_extra_timber_length', 0).to_f
      extra = setting_on?('metric') ? raw / 100 : raw * 0.0254
      step  = Sketchup.read_default('TF', 'round_up_to_nearest', 25).to_f / 100
      step  = 0.25 unless step > 0
      LengthSettings.new(extra.round(4), step.round(4), setting_on?('roundup', true))
    end

    # One row per visible timber. Measuring creates temporary geometry, so it runs
    # inside an operation that is aborted afterwards (nothing changes in the model).
    # Copies of the same component with the same scale are measured only once.
    def self.collect_rows(model)
      min_extra = Sketchup.read_default('TF', 'min_extra_timber_length', '24').to_i
      metric    = true # the houtstaat is always in mm / cm / m
      roundup   = setting_on?('roundup', true)

      timbers = model.active_entities.grep(Sketchup::ComponentInstance)
                     .reject { |t| t.hidden? || !t.layer.visible? }
      cache = {}
      rows  = []
      model.start_operation(t(:undo), true)
      begin
        timbers.each_with_index do |timber, i|
          Sketchup.status_text = format(t(:collecting), i + 1, timbers.size) if (i % 10).zero?
          key = [timber.definition.entityID, scale_key(timber.transformation)]
          dims = cache[key] ||= begin
            tdims = []
            CB_TF.get_dimensions(timber, min_extra, metric, roundup, tdims)
            tdims[0, 3]
          end
          name = timber.name.empty? ? timber.definition.name : timber.name
          rows << Row.new(name, timber.layer.name, dims[0], dims[1], dims[2])
        end
      ensure
        model.abort_operation
      end
      rows
    end

    # Axis lengths of a transformation (scale), rounded to ignore float noise.
    def self.scale_key(tr)
      a = tr.to_a
      [0, 4, 8].map { |i| Math.sqrt(a[i]**2 + a[i + 1]**2 + a[i + 2]**2).round(6) }
    end

    # ---------------------------------------------------------------
    # Excel math mirrored in Ruby (to group rows the same way Excel calculates)
    # ---------------------------------------------------------------
    def self.width_cm(row)
      (row.w.to_f / 10).round(2)
    end

    def self.depth_cm(row)
      (row.d.to_f / 10).round(2)
    end

    def self.length_m(row)
      row.l.to_f / 1000
    end

    # Same as the Data sheet formula: length + extra, rounded up to the next step.
    #   =ROUND(IF(round=1, CEILING(ROUND(length+extra,3), step), length+extra), 3)
    def self.calc_length(row, ls)
      needed = (length_m(row) + ls.extra).round(3)
      value  = ls.round ? (needed / ls.step).round(9).ceil * ls.step : needed
      value.round(3)
    end

    # ---------------------------------------------------------------
    # Workbook
    # ---------------------------------------------------------------
    def self.build_workbook(model, rows)
      book   = CB_TF::Xlsx::Workbook.new
      grid   = book.add_sheet(x(:sheet_grid))
      order  = book.add_sheet(x(:sheet_order))
      data   = book.add_sheet(x(:sheet_data))
      prices = book.add_sheet(x(:sheet_prices))

      ls         = length_settings
      refs       = fill_settings(prices, model, ls)
      last_row   = fill_data(data, model, rows, refs)

      # [row, data sheet row number], grouped by cross-section and by tag.
      data_rows = rows.each_with_index.map { |r, i| [r, FIRST_ROW + i] }
      sections  = data_rows.group_by { |r, _| [width_cm(r), depth_cm(r)] }.sort.to_h
      tags      = data_rows.group_by { |r, _| r.tag }.sort_by { |tag, _| tag.downcase }.to_h

      fill_grid(grid, data.name, sections, tags)
      fill_order(order, data.name, sections, last_row, ls)
      book
    end

    # Settings sheet: prices of this file + length settings. Returns cell references.
    def self.fill_settings(sheet, model, ls)
      ref  = ->(row) { CB_TF::Xlsx.sheet_ref(sheet.name, row, 2, absolute: true) }
      refs = {}
      sheet.set(1, 1, x(:prices_title), bold: true, size: 14)
      keys = %i[wood joint placement]
      CB_TF::Prices.labels(excel_language).zip(CB_TF::Prices.values(model)).each_with_index do |(label, value), i|
        sheet.set(3 + i, 1, label)
        sheet.set(3 + i, 2, value, numfmt: '#,##0.00', border: :thin)
        refs[keys[i]] = ref[3 + i]
      end

      sheet.set(7, 1, x(:length_title), bold: true, size: 14)
      [[:extra, :extra_label, ls.extra, '0.000'],
       [:step,  :step_label,  ls.step,  '0.00'],
       [:round, :round_label, ls.round ? 1 : 0, '0']].each_with_index do |(key, label, value, fmt), i|
        sheet.set(9 + i, 1, x(label))
        sheet.set(9 + i, 2, value, numfmt: fmt, border: :thin)
        refs[key] = ref[9 + i]
      end

      sheet.set(13, 1, x(:prices_note), color: '7F7F7F')
      sheet.width(1, 38)
      sheet.width(2, 14)
      refs
    end

    # Fills the Data sheet; returns the last timber row.
    def self.fill_data(ws, model, rows, refs)
      project = model.name.to_s.empty? ? model.title : model.name
      ws.set(2, 2, x(:detail_list), bold: true)
      ws.set(2, 3, project, bold: true)

      head = 4
      x(:headers).each_with_index do |h, i|
        ws.set(head, i + 1, h, bold: true, halign: (2..9).cover?(i + 1) ? 'right' : nil)
      end
      ws.freeze(head + 1)

      ref = ->(key, r) { CB_TF::Xlsx.ref(r, COL[key]) }
      rows.each_with_index do |row, i|
        r = FIRST_ROW + i
        ws.set(r, COL[:nr], i + 1)
        ws.set(r, COL[:label], F.new(%(#{ref[:calc_length, r]}&" "&#{ref[:abbrev, r]})))
        ws.set(r, COL[:tag], row.tag)
        ws.set(r, COL[:section], F.new(%(#{ref[:width, r]}&"-"&#{ref[:depth, r]})), numfmt: '@')
        ws.set(r, COL[:length], length_m(row), numfmt: '0.00000')
        ws.set(r, COL[:m3], F.new("#{ref[:width, r]}*#{ref[:depth, r]}*#{ref[:length, r]}/10000"), numfmt: '0.00000')
        needed = "#{ref[:length, r]}+#{refs[:extra]}"
        ws.set(r, COL[:calc_length],
               F.new("ROUND(IF(#{refs[:round]}=1,CEILING(ROUND(#{needed},3),#{refs[:step]}),#{needed}),3)"),
               numfmt: '0.000')
        ws.set(r, COL[:calc_m3], F.new("#{ref[:width, r]}*#{ref[:depth, r]}*#{ref[:calc_length, r]}/10000"), numfmt: '0.00000')
        ws.set(r, COL[:qty], 1, numfmt: '0')
        ws.set(r, COL[:width], width_cm(row))
        ws.set(r, COL[:depth], depth_cm(row))
        ws.set(r, COL[:name], row.name)
        ws.set(r, COL[:abbrev], F.new("LEFT(#{ref[:name, r]},2)"))
      end
      last = FIRST_ROW + rows.size - 1

      # Totals and prices (same layout as the original houtstaat).
      sum = ->(key) { F.new("SUM(#{ref[key, FIRST_ROW]}:#{ref[key, last]})") }
      tot = last + 3
      ws.set(tot, COL[:nr], x(:total), bold: true)
      ws.set(tot, COL[:calc_length], sum[:calc_length], bold: true, numfmt: '0.000')
      ws.set(tot, COL[:calc_m3], sum[:calc_m3], bold: true, numfmt: '0.00000')
      ws.set(tot, COL[:qty], sum[:qty], bold: true, numfmt: '0')

      wood_ref, joint_ref, place_ref = refs.values_at(:wood, :joint, :placement)
      money = { numfmt: '#,##0.00' }
      line = lambda do |row, label, formula, style = {}|
        ws.set(row, COL[:calc_length], label, style)
        ws.set(row, COL[:calc_m3], F.new(formula), money.merge(style))
        ws.set(row, COL[:qty], x(:euro), style)
      end
      line.call(tot + 2, x(:wood),      "CEILING(#{ref[:calc_m3, tot]},0.1)*#{wood_ref}")
      line.call(tot + 3, x(:joints),    "#{ref[:qty, tot]}*#{joint_ref}*2")
      line.call(tot + 4, x(:placement), "#{ref[:qty, tot]}*#{place_ref}*2")
      line.call(tot + 5, x(:total),     "SUM(#{ref[:calc_m3, tot + 2]}:#{ref[:calc_m3, tot + 4]})", bold: true)
      ws.set(tot + 3, COL[:width], x(:wood_joints))
      ws.set(tot + 3, COL[:depth], F.new("SUM(#{ref[:calc_m3, tot + 2]}:#{ref[:calc_m3, tot + 3]})"), money)
      ws.set(tot + 3, COL[:name], x(:euro))

      { 1 => 6, 2 => 20, 3 => 12, 4 => 11, 5 => 10, 6 => 10, 7 => 12, 8 => 12, 9 => 6,
        10 => 9, 11 => 9, 12 => 18, 13 => 10 }.each { |c, w| ws.width(c, w) }
      last
    end

    # Grid: tags down, cross-sections across; each cell shows a timber label from Data.
    def self.fill_grid(ws, data_name, sections, tags)
      dref = ->(r, c) { CB_TF::Xlsx.sheet_ref(data_name, r, c) }
      title_ref = CB_TF::Xlsx.sheet_ref(data_name, 2, 3, absolute: true)
      ws.set(2, 2, F.new(%("#{x(:grid_title)}"&#{title_ref})), bold: true, size: 14)

      section_keys = sections.keys
      first_col = 4
      last_col  = first_col + section_keys.size - 1
      head = { bold: true, fill: HEADER_FILL, border: :thin, halign: 'center', valign: 'center' }
      tag_style = head.merge(bold: false)
      cell = { border: :thin, halign: 'center', valign: 'top' }

      # Row 4: title over the section columns; row 5: one header per section.
      ws.style_range(4, first_col, 4, last_col, head)
      ws.set(4, first_col, x(:headers)[COL[:section] - 1], head)
      ws.merge(4, first_col, 4, last_col)
      section_keys.each_with_index do |key, i|
        ws.set(5, first_col + i, F.new(dref[sections[key].first[1], COL[:section]]), head.merge(numfmt: '@'))
        ws.width(first_col + i, 12)
      end

      row = 6
      tags.each_value do |tag_rows|
        by_section = tag_rows.group_by { |r, _| [width_cm(r), depth_cm(r)] }
        height = by_section.values.map(&:size).max

        ws.style_range(row, 3, row + height - 1, 3, tag_style)
        ws.set(row, 3, F.new(dref[tag_rows.first[1], COL[:tag]]), tag_style)
        ws.merge(row, 3, row + height - 1, 3)

        ws.style_range(row, first_col, row + height - 1, last_col, cell)
        section_keys.each_with_index do |key, i|
          (by_section[key] || []).each_with_index do |(_, data_row), k|
            ws.set(row + k, first_col + i, F.new(dref[data_row, COL[:label]]), cell)
          end
        end
        row += height
      end

      # Column B: one merged label next to all tag rows.
      ws.style_range(6, 2, row - 1, 2, head)
      ws.set(6, 2, x(:headers)[COL[:tag] - 1], head)
      ws.merge(6, 2, row - 1, 2)
      ws.width(2, 8)
      ws.width(3, 16)
      ws.freeze(6, 4)
    end

    # Order list: one column per cross-section, "quantity X length m" per length.
    # Quantities are COUNTIFS on the Data sheet, so they follow edits there.
    def self.fill_order(ws, data_name, sections, last_row, ls)
      range = lambda do |c|
        CB_TF::Xlsx.sheet_ref(data_name, FIRST_ROW, c, absolute: true) + ':' +
          CB_TF::Xlsx.ref(last_row, c, absolute: true)
      end

      cols  = [sections.size, 6].max
      title = { bold: true, size: 16, halign: 'center', valign: 'center', border: :thick_bottom }
      title_ref = CB_TF::Xlsx.sheet_ref(data_name, 2, 3, absolute: true)
      ws.style_range(2, 1, 2, cols, title)
      ws.set(2, 1, F.new(%("#{x(:order_title)}"&#{title_ref})), title)
      ws.merge(2, 1, 2, cols)

      head = { bold: true, fill: ORDER_FILL, border: :thin, halign: 'center', valign: 'center', numfmt: '@' }
      cell = { border: :thin, halign: 'center', valign: 'center' }
      lengths_per_section = sections.transform_values { |rs| rs.map { |r, _| calc_length(r, ls) }.uniq.sort }
      max_len = lengths_per_section.values.map(&:size).max || 0

      sections.each_with_index do |((w, d), section_rows), i|
        col = 1 + i
        ws.style_range(5, col, 4 + max_len, col, cell) if max_len > 0
        ws.set(4, col, F.new(CB_TF::Xlsx.sheet_ref(data_name, section_rows.first[1], COL[:section])), head)
        lengths_per_section[[w, d]].each_with_index do |len, k|
          n   = CB_TF::Xlsx.number(len)
          cnt = "COUNTIFS(#{range[COL[:width]]},#{CB_TF::Xlsx.number(w)}," \
                "#{range[COL[:depth]]},#{CB_TF::Xlsx.number(d)}," \
                "#{range[COL[:calc_length]]},#{n})"
          ws.set(5 + k, col, F.new(%(#{cnt}&" X "&#{n}&"m")), cell)
        end
        ws.width(col, 14)
      end
    end
  end
end
