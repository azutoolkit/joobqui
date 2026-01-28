module JoobQUI
  class Pricing::IndexPage
    include Response
    include Templates::Renderable

    PLANS = [
      {
        name:        "Free",
        id:          "free",
        description: "Perfect for getting started",
        price:       {monthly: 0, yearly: 0},
        features:    [
          "Up to 3 queues",
          "Basic dashboard",
          "7-day job history",
          "Community support",
        ],
        cta:     "Get Started",
        popular: false,
      },
      {
        name:        "Team",
        id:          "team",
        description: "For growing teams and projects",
        price:       {monthly: 29, yearly: 290},
        features:    [
          "Unlimited queues",
          "Pro analytics dashboard",
          "30-day job history",
          "Real-time percentile tracking",
          "Custom alert rules",
          "CSV/JSON export",
          "Priority email support",
        ],
        cta:     "Start Free Trial",
        popular: true,
      },
      {
        name:        "Enterprise",
        id:          "enterprise",
        description: "For large-scale operations",
        price:       {monthly: 99, yearly: 990},
        features:    [
          "Everything in Team",
          "90-day job history",
          "PDF report generation",
          "SSO/SAML integration",
          "Custom SLA",
          "Dedicated support",
          "On-premise option",
        ],
        cta:     "Contact Sales",
        popular: false,
      },
    ]

    def render
      view data: {
        plans:                  PLANS,
        stripe_publishable_key: StripeService.publishable_key,
        is_authenticated:       JoobQUI.session.current_session.authenticated?,
      }
    end
  end
end
