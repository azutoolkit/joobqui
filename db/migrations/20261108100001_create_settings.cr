module JoobQUI::Migrations
  # The settings an admin changes in the console (`JoobQUI::Settings::Catalog`, stored `Database`), shared by every
  # instance. A secret's value is sealed (`SecretBox`, bound to "setting:<name>").
  class CreateSettings < CQL::Migration(20261108100001_i64)
    def up
      schema.table :settings do
        primary :name, String, auto_increment: false, sql_type: :text
        text :value
        column :updated_at, Time, sql_type: :timestamptz
        varchar :updated_by, size: 255
      end
      schema.settings.create!
    end

    def down
      schema.settings.drop!
    end
  end
end
