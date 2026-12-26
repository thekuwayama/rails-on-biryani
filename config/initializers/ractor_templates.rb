# Compile templates on the main Ractor.
#
# Rails compiles a template without strict locals in the Ractor that renders it. Ruby 4.1 does not
# let a Ractor define methods in a class that another Ractor created (rails/rails#58736), so this
# fails. Here the main Ractor compiles each template once and shares the result.
# Remove this file once rails/rails#58736 is fixed.
module RactorTemplates
  @compiled = {}.freeze

  class << self
    # Every Ractor may read this, because the Hash is shareable. Only the main Ractor replaces it.
    attr_reader :compiled

    def fetch(unbound, locals)
      key = [ unbound.identifier_for_ractor, locals ].freeze
      @compiled[key] || Ractor::Dispatch.main.run { RactorTemplates.compile(unbound, locals, key) }
    end

    # Runs on one thread of the main Ractor.
    def compile(unbound, locals, key)
      @compiled[key] || begin
        template = unbound.send(:build_template, locals)
        template.send(:compile!, VIEW)
        template = Ractor.make_shareable(template.freeze)
        @compiled = Ractor.make_shareable(@compiled.merge(key => template))
        template
      end
    end
  end

  module UnboundTemplate
    def identifier_for_ractor = @identifier

    def bind_locals(locals)
      return super if @strict_locals_template || !frozen?

      RactorTemplates.fetch(self, Ractor.make_shareable(normalize_locals(locals)))
    end
  end
end

ActiveSupport.on_load(:before_ractorize) do
  require "ractor/dispatch"
  view = ActionView::LookupContext.view_context_class.new(ActionView::LookupContext.new([]), {}, nil)
  RactorTemplates.const_set(:VIEW, view)
  ActionView::UnboundTemplate.prepend(RactorTemplates::UnboundTemplate)
end
