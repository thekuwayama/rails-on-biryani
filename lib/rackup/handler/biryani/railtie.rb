# frozen_string_literal: true

module Rackup
  module Handler
    module Biryani
      # Settings that Ractors need, applied over config/environments/*.rb. This file is loaded only by
      # `bin/rails server -u biryani`, so the app keeps its own settings on any other server.
      class Railtie < Rails::Railtie
        initializer "biryani.config", after: :load_environment_config, before: :load_environment_hook do |app|
          # Find Procs and objects that can't be shared at boot, not in a request.
          ActiveSupport::Ractors.unshareable_proc_action = :raise

          # The default logger has a Monitor, which can't be shared.
          app.config.logger = ActiveSupport::TaggedLogging.new(ActiveSupport::Ractors::Logger.new($stdout))

          # Solid Cache has a thread pool, which can't be shared.
          app.config.cache_store = :null_store

          # Action Cable needs WebSocket, and its route can't be shared.
          app.config.action_cable.mount_path = nil if app.config.respond_to?(:action_cable)
        end

        # Propshaft and importmap-rails memoize on first use, which fails once the app is frozen.
        config.after_initialize do |app|
          assets = app.assets
          assets.prefix
          assets.load_path.assets.each { |asset| [ asset.digested_path, asset.content_type ] }
          Importmap::Map.prepend(FrozenImportmap)
          helpers = ApplicationController.helpers
          helpers.stylesheet_link_tag(:app)
          helpers.stylesheet_link_tag(:all)
          helpers.javascript_importmap_tags
        end

        module FrozenImportmap
          private

          def cache_as(name) = frozen? ? @cache.fetch(name.to_s) { yield } : super
        end
      end
    end
  end
end
