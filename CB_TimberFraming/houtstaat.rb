# encoding: UTF-8
#
# houtstaat.rb - Excel timber list ("houtstaat") based on a pivot template.
#
# Custom addition, not part of Clark Bremer's TF Extensions. It lives in its own
# file so that upstream updates can be merged with (almost) no conflicts.
#
# * Lists every visible timber individually with its tag (layer), size and length.
# * Copies the pivot template (pivot.xlsm if present, otherwise pivot.xls) to the
#   chosen location, fills the "Data" sheet and adds price totals.
# * Prices come from the SketchUp file (see prices.rb) and are written to
#   Control!C16:C18, which the formulas below refer to.
# * The template is NOT in git (it holds company data): place pivot.xls (or
#   pivot.xlsm) next to this file by hand. See .gitignore.
# * Requires Microsoft Excel (Windows). The Excel content itself stays in Dutch
#   because the template, pivot tables and macros depend on it.
require 'sketchup.rb'
require 'fileutils'
require 'CB_TimberFraming/prices.rb'

module CB_TF
  module Houtstaat
    TEMPLATES  = ['pivot.xlsm', 'pivot.xls'].freeze # first one found is used
    DATA_SHEET = 3                                  # index of the "Data" sheet

    Row = Struct.new(:name, :tag, :w, :d, :l)

    STRINGS = {
      'en' => {
        menu:          'Timber list (Excel pivot)...',
        save_title:    'Save timber list',
        not_saved:     'Timber list not saved.',
        no_template:   'Excel template not found (pivot.xlsm / pivot.xls) in:',
        collecting:    'Collecting timbers: %d / %d',
        filling:       'Filling Excel file...',
        save_error:    "Error saving the Excel file (is it open in Excel?).\nClose Excel and export again.",
        saved:         'Timber list saved:',
        error:         'Error creating timber list:'
      },
      'nl' => {
        menu:          'Houtstaat (Excel pivot)...',
        save_title:    'Houtstaat opslaan',
        not_saved:     'Houtstaat niet opgeslagen.',
        no_template:   'Excel sjabloon niet gevonden (pivot.xlsm / pivot.xls) in:',
        collecting:    'Balken verzamelen: %d / %d',
        filling:       'Excel bestand invullen...',
        save_error:    "Fout bij opslaan van het Excel bestand (is het open in Excel?).\nSluit Excel en exporteer opnieuw.",
        saved:         'Houtstaat opgeslagen:',
        error:         'Fout bij maken van de houtstaat:'
      }
    }.freeze

    def self.t(key)
      lang = CB_TF::Prices.language
      (STRINGS[lang] || STRINGS['en'])[key] || STRINGS['en'][key]
    end

    def self.add_menu_items(menu)
      menu.add_item(t(:menu)) { CB_TF::Houtstaat.export }
    end

    # ---------------------------------------------------------------
    # Helpers
    # ---------------------------------------------------------------
    def self.template_path
      TEMPLATES.map { |f| File.join(__dir__, f) }.find { |p| File.exist?(p) }
    end

    # TF settings were stored as 0/1 in older versions and true/false now.
    def self.setting_on?(key)
      v = Sketchup.read_default('TF', key, false)
      v == true || v.to_s == '1' || v.to_s == 'true'
    end

    # One row per visible timber (no condensing: the pivot table does the grouping).
    def self.collect_rows(model)
      min_extra = Sketchup.read_default('TF', 'min_extra_timber_length', '24').to_i
      metric    = setting_on?('metric')
      roundup   = setting_on?('roundup')

      timbers = model.active_entities.grep(Sketchup::ComponentInstance)
                     .reject { |t| t.hidden? || !t.layer.visible? }
      tdims = []
      timbers.each_with_index.map do |timber, i|
        Sketchup.status_text = format(t(:collecting), i + 1, timbers.size)
        CB_TF.get_dimensions(timber, min_extra, metric, roundup, tdims)
        name = timber.name.empty? ? timber.definition.name : timber.name
        Row.new(name, timber.layer.name, tdims[0], tdims[1], tdims[2])
      end
    end

    # ---------------------------------------------------------------
    # Export
    # ---------------------------------------------------------------
    def self.export
      model    = Sketchup.active_model
      template = template_path
      unless template
        UI.messagebox("#{t(:no_template)}\n#{__dir__}")
        return
      end
      # No prices in this file yet: ask first (cancel = no export).
      return unless CB_TF::Prices.set?(model) || CB_TF::Prices.edit(model)

      ext       = File.extname(template) # .xlsm or .xls, same as the template
      dir       = model.path.empty? ? '' : File.dirname(model.path)
      base_name = model.path.empty? ? 'houtstaat' : File.basename(model.path, '.*')
      out_file  = UI.savepanel(t(:save_title), dir, base_name + ext)
      unless out_file
        UI.messagebox(t(:not_saved))
        return
      end
      out_file = File.join(File.dirname(out_file), File.basename(out_file, '.*') + ext)

      rows = collect_rows(model)

      require 'win32ole'
      excel = WIN32OLE.new('Excel.Application')
      unless file_loaded?('excel_constants')
        WIN32OLE.const_load(excel, CB_TF::ExcelConst)
        file_loaded('excel_constants')
      end

      File.delete(out_file) if File.exist?(out_file)
      FileUtils.cp(template, out_file)
      excel.visible = true
      workbook = excel.Workbooks.Open(out_file.tr('/', '\\'))

      Sketchup.status_text = t(:filling)
      fill_data_sheet(workbook.Worksheets(DATA_SHEET), model, rows)
      CB_TF::Prices.write_to_workbook(workbook, model)

      begin
        workbook.Save
      rescue StandardError
        UI.messagebox(t(:save_error))
        return
      end
      workbook.Close(1)
      workbook = nil
      Sketchup.status_text = ''
      UI.messagebox("#{t(:saved)}\n#{out_file}")
    rescue Exception => e
      puts "Houtstaat: #{e.class}: #{e.message}\n#{e.backtrace&.first(5)&.join("\n")}"
      UI.messagebox("#{t(:error)}\n#{e.message}")
    ensure
      if excel
        begin
          excel.Quit if workbook.nil?
        rescue StandardError
          nil
        end
      end
      model.definitions.purge_unused if model
    end

    # Fills the "Data" sheet. Formulas use Dutch function names and separators,
    # exactly as in the original houtstaat export.
    def self.fill_data_sheet(ws, model, rows)
      ws.name = 'Data'

      { 'a' => '0', 'c' => '0,00000', 'd' => 'text', 'e' => '0,00000', 'f' => '0,00000',
        'g' => '0,000', 'h' => '0,00000', 'i' => '0', 'j' => '0', 'k' => '0' }
        .each { |col, fmt| ws.columns(col).NumberFormat = fmt }

      { 'a' => 10, 'b' => 20, 'c' => 7, 'd' => 7, 'e' => 7, 'f' => 7, 'g' => 15,
        'h' => 15, 'i' => 15, 'j' => 7, 'k' => 7, 'l' => 10, 'm' => 10 }
        .each { |col, width| ws.columns(col).columnwidth = width }

      ws.cells(2, 3).value = model.name # customer / project name

      row = 4
      ['#', 'Naam voor houtstaat', 'layer', 'combinaties', 'normale lengte', 'normale m3',
       'berekende lengte', 'berekende m3', 'QTY', 'balk breedte', 'balk dikte',
       'balknaam', 'Balknaam afkorting'].each_with_index do |header, i|
        ws.cells(row, i + 1).value = header
      end
      ws.rows(row).font.bold = true
      (2..9).each { |col| ws.cells(row, col).HorizontalAlignment = CB_TF::ExcelConst::XlHAlignRight }

      row += 1
      top = row
      rows.each do |r|
        ws.cells(row, 3).value   = r.tag                                   # C layer
        ws.cells(row, 5).value   = r.l.to_f / 1000                         # E length (m)
        ws.cells(row, 7).formula = "=AFRONDEN.N.VEELVOUD(AFRONDEN.NAAR.BOVEN((E#{row} + 0,15);1);0,25)" # G
        ws.cells(row, 9).value   = 1                                       # I qty
        ws.cells(row, 10).value  = (r.w.to_f / 10).round(2)                # J width (cm)
        ws.cells(row, 11).value  = (r.d.to_f / 10).round(2)               # K depth (cm)
        ws.cells(row, 4).formula = "=J#{row} & Teken(45) & K#{row}"        # D combination
        ws.cells(row, 8).formula = "=(J#{row} * K#{row} * G#{row})/10000"  # H calculated m3
        ws.cells(row, 12).value  = r.name                                  # L timber name
        ws.cells(row, 6).formula = "=(J#{row} * K#{row} * E#{row})/10000"  # F normal m3
        ws.cells(row, 13).formula = "=links(L#{row};2)"                    # M name abbreviation
        ws.cells(row, 2).formula = "=(G#{row} & Teken(32)& M#{row})"       # B label
        row += 1
      end
      return if rows.empty?

      last = row - 1
      row += 2
      ws.cells(row, 1).value   = 'Totaal'
      ws.cells(row, 9).formula = "=som(I#{top}:I#{last})" # total number of timbers
      ws.cells(row, 7).formula = "=som(G#{top}:G#{last})" # total length (m)
      ws.cells(row, 8).formula = "=som(H#{top}:H#{last})" # total volume (m3)
      totals = row

      row += 2
      ws.cells(row, 7).value   = 'Hout'
      ws.cells(row, 8).formula = "=AFRONDEN.BOVEN((H#{totals});0,1)*Control!C16"
      ws.cells(row, 9).value   = 'Euro'
      row += 1
      ws.cells(row, 7).value    = 'Kappen'
      ws.cells(row, 8).formula  = "=I#{totals}*Control!C17*2"
      ws.cells(row, 9).value    = 'Euro'
      ws.cells(row, 10).value   = 'Totaal kappen + hout'
      ws.cells(row, 11).formula = "=som(H#{row - 1}:H#{row})"
      ws.cells(row, 12).value   = 'Euro'
      row += 1
      ws.cells(row, 7).value   = 'Plaatsen'
      ws.cells(row, 8).formula = "=I#{totals}*Control!C18*2"
      ws.cells(row, 9).value   = 'Euro'
      row += 1
      ws.cells(row, 7).value   = 'Totaal'
      ws.cells(row, 8).formula = "=som(H#{row - 3}:H#{row - 1})"
      ws.cells(row, 9).value   = 'Euro'
    end
  end
end
