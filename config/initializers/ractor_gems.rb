# Make the libraries that toy_app uses work in non-main Ractors. Nothing here runs unless the app is
# ractorized. Each part can go once the library it names works in Ractors by itself.

# Active Record: attribute methods are defined lazily under a Mutex; define them on the main Ractor.
ActiveSupport.on_load(:before_ractorize) do
  models = ActiveRecord::Base.descendants.reject(&:abstract_class?)
  models.select(&:table_exists?).each(&:define_attribute_methods)
end

# jbuilder keeps this mutable Hash in a class instance variable.
ActiveSupport.on_load(:before_ractorize) do
  Ractor.make_shareable(JbuilderTemplate.template_lookup_options)
end

# `allow_browser` uses the useragent gem, whose constants are mutable Arrays and Hashes.
ActiveSupport.on_load(:before_ractorize) do
  require "useragent"
  freeze_constants = lambda do |mod|
    mod.constants(false).each do |name|
      value = mod.const_get(name)
      if value.is_a?(Module) then freeze_constants.call(value) if value.name&.start_with?("UserAgent")
      else Ractor.make_shareable(value)
      end
    end
  end
  freeze_constants.call(UserAgent)
end
