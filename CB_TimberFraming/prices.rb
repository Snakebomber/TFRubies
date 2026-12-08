# encoding: UTF-8
#
# prices.rb - TF prices stored per SketchUp file
#
# * Each .skp file stores its own prices (model attributes, saved inside the .skp).
# * Global defaults live in SketchUp's preferences (on this computer only) and are
#   used for new files. No real prices are stored in this source code.
# * Opening a saved file without prices asks for them (pre-filled with the defaults).
# * A new file gets the defaults written into it on its first save, once defaults are set.
# * The timber list export writes the file's prices into Control!C16:C18 of the workbook.
# * UI text follows SketchUp's language (Dutch or English; English is the fallback).
require 'sketchup.rb'

module CB_TF
  module Prices
    DICT = 'TF_Prices'.freeze # attribute dictionary in the model
    PREF = 'TF_Prices'.freeze # SketchUp preferences section for defaults

    # key, cell on the "Control" sheet
    FIELDS = [
      ['wood_m3',         'C16'],
      ['joint',           'C17'],
      ['placement_joint', 'C18']
    ].freeze

    # ---------------------------------------------------------------
    # Translations (add a language by adding a block with its code)
    # ---------------------------------------------------------------
    STRINGS = {
      'en' => {
        'wood_m3'         => 'Price per m³ wood (€)',
        'joint'           => 'Price per joint (€)',
        'placement_joint' => 'Placement price per joint (€)',
        :also_default     => 'Also use as default for new files?',
        :yes              => 'Yes',
        :no               => 'No',
        :title_model      => 'TF prices for this file',
        :title_defaults   => 'TF default prices (new files)',
        :title_missing    => 'No TF prices in %s - please set them',
        :menu_model       => 'Prices (this file)...',
        :menu_defaults    => 'Default prices (new files)...',
        :undo             => 'Set TF prices'
      },
      'nl' => {
        'wood_m3'         => 'Prijs per m³ hout (€)',
        'joint'           => 'Prijs per verbinding (€)',
        'placement_joint' => 'Prijs plaatsing per verbinding (€)',
        :also_default     => 'Ook als standaard voor nieuwe bestanden?',
        :yes              => 'Ja',
        :no               => 'Nee',
        :title_model      => 'TF prijzen voor dit bestand',
        :title_defaults   => 'TF standaard prijzen (nieuwe bestanden)',
        :title_missing    => 'Geen TF prijzen in %s - stel ze in',
        :menu_model       => 'Prijzen (dit bestand)...',
        :menu_defaults    => 'Standaard prijzen (nieuwe bestanden)...',
        :undo             => 'TF prijzen instellen'
      }
    }.freeze

    def self.language
      lang = Sketchup.get_locale.to_s[0, 2].downcase
      STRINGS.key?(lang) ? lang : 'en'
    end

    def self.t(key)
      STRINGS[language][key] || STRINGS['en'][key] || key.to_s
    end

    def self.labels
      FIELDS.map { |key, *| t(key) }
    end

    # ---------------------------------------------------------------
    # Defaults (for new files)
    # ---------------------------------------------------------------
    # Defaults are 0 until set on this computer (no real prices in the source code).
    def self.defaults
      FIELDS.map { |key, _cell| Sketchup.read_default(PREF, key, 0.0).to_f }
    end

    def self.defaults_set?
      FIELDS.all? { |key, _cell| !Sketchup.read_default(PREF, key).nil? }
    end

    def self.save_defaults(values)
      FIELDS.each_with_index { |(key, *), i| Sketchup.write_default(PREF, key, values[i].to_f) }
    end

    # ---------------------------------------------------------------
    # Per-model values
    # ---------------------------------------------------------------
    def self.set?(model)
      FIELDS.all? { |key, *| !model.get_attribute(DICT, key).nil? }
    end

    # The model's prices; falls back to the defaults for anything missing.
    def self.values(model = Sketchup.active_model)
      d = defaults
      FIELDS.each_with_index.map { |(key, *), i| model.get_attribute(DICT, key, d[i]).to_f }
    end

    def self.write(model, values)
      FIELDS.each_with_index { |(key, *), i| model.set_attribute(DICT, key, values[i].to_f) }
    end

    # Write as an undoable operation (marks the model as modified).
    def self.store(model, values)
      model.start_operation(t(:undo), true)
      write(model, values)
      model.commit_operation
    end

    # ---------------------------------------------------------------
    # Dialogs
    # ---------------------------------------------------------------
    def self.edit(model = Sketchup.active_model, title = t(:title_model))
      prompts = labels + [t(:also_default)]
      choices = ['', '', '', "#{t(:yes)}|#{t(:no)}"]
      # First time on this computer: suggest saving the entered prices as defaults.
      also_default = defaults_set? ? t(:no) : t(:yes)
      input = UI.inputbox(prompts, values(model) + [also_default], choices, title)
      return false unless input

      vals = input[0, FIELDS.size].map(&:to_f)
      store(model, vals)
      save_defaults(vals) if input.last == t(:yes)
      true
    end

    def self.edit_defaults
      input = UI.inputbox(labels, defaults, t(:title_defaults))
      save_defaults(input.map(&:to_f)) if input
    end

    # Ask for prices if a saved model has none (deferred until the model is fully open).
    def self.check_model(model)
      return if model.nil? || model.path.to_s.empty? || set?(model)
      return if @asking

      @asking = true
      timer = UI.start_timer(0.3, false) do
        UI.stop_timer(timer) # a modal dialog inside a timer can make it repeat
        begin
          if Sketchup.active_model == model && !set?(model)
            edit(model, format(t(:title_missing), File.basename(model.path)))
          end
        ensure
          @asking = false
        end
      end
    end

    # ---------------------------------------------------------------
    # Excel export
    # ---------------------------------------------------------------
    def self.write_to_workbook(workbook, model = Sketchup.active_model)
      sheet = workbook.Worksheets('Control')
      values(model).each_with_index { |v, i| sheet.Range(FIELDS[i][1]).Value = v }
    end

    # ---------------------------------------------------------------
    # Menu (called once from tf.rb)
    # ---------------------------------------------------------------
    def self.add_menu_items(menu)
      menu.add_item(t(:menu_model)) { CB_TF::Prices.edit }
      menu.add_item(t(:menu_defaults)) { CB_TF::Prices.edit_defaults }
    end

    # ---------------------------------------------------------------
    # Observers
    # ---------------------------------------------------------------
    class ModelObserver < Sketchup::ModelObserver
      # New (or old) files without prices get the defaults when saved (once defaults exist).
      def onPreSaveModel(model)
        Prices.write(model, Prices.defaults) if Prices.defaults_set? && !Prices.set?(model)
      end
    end

    class AppObserver < Sketchup::AppObserver
      def onNewModel(model)
        Prices.attach(model)
      end

      def onOpenModel(model)
        Prices.attach(model)
        Prices.check_model(model)
      end
    end

    def self.attach(model)
      @model_observer ||= ModelObserver.new
      model.remove_observer(@model_observer)
      model.add_observer(@model_observer)
    end

    unless file_loaded?(__FILE__)
      Sketchup.add_observer(AppObserver.new)
      attach(Sketchup.active_model)
      check_model(Sketchup.active_model)
      file_loaded(__FILE__)
    end
  end
end
