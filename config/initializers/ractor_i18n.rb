# i18n 1.15.2 keeps its settings in class variables, which non-main Ractors can't read.
# Take a frozen snapshot when the app is ractorized, and read it from non-main Ractors.
# Remove this file once i18n supports Ractors.
module I18nRactor
  SETTINGS = %i[
    default_locale available_locales available_locales_set default_separator enforce_available_locales
    exception_handler missing_interpolation_argument_handler interpolation_patterns load_path backend
  ].freeze

  module Config
    SETTINGS.each do |name|
      define_method(name, &Ractor.shareable_proc { Ractor.main? ? super() : SNAPSHOT.fetch(name) })
    end

    def available_locales_initialized?
      Ractor.main? ? super : true
    end
  end

  module Fallbacks
    def fallbacks = Ractor.main? ? super : FALLBACKS
  end

  module NormalizeKey
    private

    # The original memoizes into a class variable.
    def normalize_key(key, separator)
      return super if Ractor.main?
      return key.flat_map { |k| normalize_key(k, separator) } if key.is_a?(Array)

      key.to_s.split(separator).reject(&:empty?).map do |k|
        case k
        when /\A[-+]?([1-9]\d*|0)\z/ then k.to_i
        when "true" then true
        when "false" then false
        else k.to_sym
        end
      end
    end
  end

  # Concurrent::Hash with a default proc -> plain Hash
  def self.plain(obj)
    case obj
    when Hash then obj.to_h { |k, v| [ k, plain(v) ] }
    when Array then obj.map { |v| plain(v) }
    when Proc then Ractor.shareable?(obj) ? obj : Ractor.shareable_lambda(&obj)
    else obj.frozen? ? obj : obj.dup
    end
  end

  def self.install!
    config = I18n.config
    backend = config.backend
    backend.eager_load!
    frozen_backend = backend.dup
    frozen_backend.instance_variable_set(:@translations, {}.merge(plain(backend.translations)))

    snapshot = SETTINGS.to_h { |name| [ name, name == :backend ? frozen_backend : config.public_send(name).dup ] }
    raiser = Ractor.shareable_lambda { |key, hash, string| raise I18n::MissingInterpolationArgument.new(key, hash, string) }
    snapshot[:missing_interpolation_argument_handler] = raiser
    const_set(:SNAPSHOT, Ractor.make_shareable(snapshot))

    cache = I18n.const_get(:INTERPOLATION_PATTERNS_CACHE)
    cache[I18n::DEFAULT_INTERPOLATION_PATTERNS] # warm up, then freeze
    cache.default_proc = nil
    Ractor.make_shareable(cache)
    Ractor.make_shareable(I18n::RESERVED_KEYS)
    Ractor.make_shareable(I18n.reserved_keys_pattern)

    if I18n.respond_to?(:fallbacks)
      const_set(:FALLBACKS, Ractor.make_shareable(I18n.available_locales.to_h { |l| [ l, I18n.fallbacks[l].to_a.dup ] }))
      I18n.singleton_class.prepend(Fallbacks)
    end

    I18n::Config.prepend(Config)
    I18n.singleton_class.prepend(NormalizeKey)
  end
end

ActiveSupport.on_load(:before_ractorize) { I18nRactor.install! }
