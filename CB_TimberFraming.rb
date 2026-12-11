# Register and Load TF Extensions
require 'sketchup.rb'
require 'extensions.rb'

# Make `require "CB_TimberFraming/..."` work no matter where this plugin lives
# (Plugins folder, or a development folder loaded by DevLoader).
$LOAD_PATH.unshift(__dir__) unless $LOAD_PATH.include?(__dir__)

# Everything inside our own module (Extension Warehouse requirement)
module CB_TF
  unless file_loaded?(__FILE__)
    base_name = "CB_TimberFraming"
    require "#{base_name}/version.rb"
    tf_extensions = SketchupExtension.new "TF Extensions", File.join(__dir__, base_name, "tf.rb")
    tf_extensions.version = CB_TF.const_get("#{base_name}_VERSION")
    tf_extensions.description = "Extensions for Timber Framers."
    tf_extensions.copyright = "Copyright (c) 2023, Clark Bremer"
    tf_extensions.creator = "Clark Bremer"
    Sketchup.register_extension tf_extensions, true
    file_loaded(__FILE__)
  end
end
