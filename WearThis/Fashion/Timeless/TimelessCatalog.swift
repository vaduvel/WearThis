import Foundation

struct TimelessCatalog: Decodable, Sendable {
    struct Collection: Decodable, Identifiable, Sendable {
        let id: String
        let display_name: String
        let description_ro: String
        let palette_strategy_ref: String
        let source_ids: [String]
    }

    struct Requirement: Decodable, Sendable {
        let role: String
        let field: String
        let `in`: [String]
        var roles: Set<String> { Set(role.split(separator: "|").map(String.init)) }
    }

    struct Recipe: Decodable, Sendable {
        let id: String
        let collection_id: String
        let base_recipe_ref: String
        let identity_requirements: [Requirement]
        let palette_strategy_ref: String
        let occasion_intersection: [Occasion]
        let season_intersection: [WearSeason]
    }

    struct Variant: Decodable, Sendable {
        let id: String
        let collection_id: String
        let season: WearSeason
        let recipe_refs: [String]
    }

    struct Palette: Decodable, Sendable {
        let id: String
        let allowed: Set<String>?
        let required_groups: [Set<String>]
    }

    struct BaselineRecipe: Decodable, Sendable {
        let id: String
        let dress_codes: [FashionDressCode]
        let required: [String: Set<String>]
        let optional: [String: Set<String>]
    }

    private struct Baseline: Decodable { let recipes: [BaselineRecipe] }
    private struct Document: Decodable {
        let version, archiveSHA256: String
        let collections: [Collection]
        let recipes: [Recipe]
        let variants: [Variant]
        let palettes: [Palette]
        let sourceIDs: [String]
    }

    let version: String
    let collections: [Collection]
    let recipes: [Recipe]
    let variants: [Variant]
    let palettes: [String: Palette]
    let baseline: [String: BaselineRecipe]
    enum Invalid: Error { case document }

    static let bundled: Self? = {
        guard let catalog = Bundle.main.url(forResource: "wearthis-timeless-v1", withExtension: "json"),
              let baseline = Bundle.main.url(forResource: "pfie2-outfit_recipes", withExtension: "json") else { return nil }
        return try? Self(catalog: Data(contentsOf: catalog), baseline: Data(contentsOf: baseline))
    }()

    init(catalog: Data, baseline: Data) throws {
        let decoder = JSONDecoder()
        let input = try decoder.decode(Document.self, from: catalog)
        let base = try decoder.decode(Baseline.self, from: baseline).recipes
        func unique<T>(_ items: [T], by key: KeyPath<T, String>) -> Bool {
            Set(items.map { $0[keyPath: key] }).count == items.count
        }
        let collections = Set(input.collections.map(\.id))
        let knownSources = Set(input.sourceIDs)
        let paletteIDs = Set(input.palettes.map(\.id))
        let baseIDs = Set(base.map(\.id))
        let roleIDs = Set(FashionRole.allCases.filter { $0 != .unknown }.map(\.rawValue))
        let requirementFields: Set<String> = ["subtype", "pattern", "material", "color", "bretonVerified"]
        guard input.version == "timeless-1.0",
              input.archiveSHA256 == "bbffe2c13ccfb9da8764328466aafb627dfd7f21e6632842bae758884c127a32",
              input.collections.count == 26, input.recipes.count == 91, input.variants.count == 97,
              input.palettes.count == 8, knownSources.count == 28,
              unique(input.collections, by: \.id), unique(input.recipes, by: \.id),
              unique(input.variants, by: \.id), unique(input.palettes, by: \.id), unique(base, by: \.id),
              input.collections.allSatisfy({ paletteIDs.contains($0.palette_strategy_ref) && Set($0.source_ids).isSubset(of: knownSources) }),
              input.recipes.allSatisfy({ recipe in collections.contains(recipe.collection_id) && baseIDs.contains(recipe.base_recipe_ref)
                  && paletteIDs.contains(recipe.palette_strategy_ref) && !recipe.occasion_intersection.isEmpty && !recipe.season_intersection.isEmpty
                  && recipe.identity_requirements.allSatisfy({ requirementFields.contains($0.field) && !$0.roles.isEmpty
                      && $0.roles.isSubset(of: roleIDs) && !$0.in.isEmpty }) })
        else { throw Invalid.document }
        let recipeIndex = Dictionary(uniqueKeysWithValues: input.recipes.map { ($0.id, $0) })
        guard input.variants.allSatisfy({ variant in
            !variant.recipe_refs.isEmpty && variant.recipe_refs.allSatisfy { id in
                recipeIndex[id].map { $0.collection_id == variant.collection_id
                    && $0.season_intersection.contains(variant.season) } ?? false
            }
        }) else { throw Invalid.document }
        version = input.version
        self.collections = input.collections
        recipes = input.recipes
        variants = input.variants
        palettes = Dictionary(uniqueKeysWithValues: input.palettes.map { ($0.id, $0) })
        self.baseline = Dictionary(uniqueKeysWithValues: base.map { ($0.id, $0) })
    }

    func applicable(to collectionID: String, context: RecommendationContext) -> [Recipe] {
        let variantIDs = context.season.map { season in Set(variants.filter {
            $0.collection_id == collectionID && $0.season == season
        }.flatMap(\.recipe_refs)) }
        guard let occasion = context.occasion else { return [] }
        return recipes.filter { recipe in
            recipe.collection_id == collectionID && recipe.occasion_intersection.contains(occasion)
                && (variantIDs?.contains(recipe.id) ?? true)
                && (context.conditions.dressCode.map { code in baseline[recipe.base_recipe_ref]?.dress_codes.contains(code) == true } ?? true)
        }
    }
}
