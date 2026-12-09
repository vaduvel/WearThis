import Testing
@testable import WearThis

struct WearOutfitCompositionTests {
    @Test func onePieceAndFootwearUseIndependentPhotographicSlotsWithoutDuplicatingItems() {
        let dress = Garment(name: "Rochie", category: .dress, color: .navy)
        let shoes = Garment(name: "Pantofi", category: .shoes, color: .black)
        let layout = WearOutfitComposition(garments: [shoes, dress, shoes], placements: nil)
        #expect(layout.left.map(\.id) == [dress.id])
        #expect(layout.right.map(\.id) == [shoes.id])
        #expect(layout.weight(dress) > layout.weight(shoes))
    }

    @Test func savedPlacementMovesTheOvershirtToTheLayerColumn() {
        let tee = Garment(name: "Tricou", category: .shirts, color: .white)
        let layer = Garment(name: "Cămașă deschisă", category: .shirts, color: .blue)
        let pants = Garment(name: "Pantaloni", category: .trousers, color: .gray)
        let shoes = Garment(name: "Pantofi", category: .shoes, color: .black)
        let layout = WearOutfitComposition(garments: [tee, pants, shoes, layer], placements: [
            .init(garmentID: tee.id, role: .top), .init(garmentID: layer.id, role: .midLayer),
            .init(garmentID: pants.id, role: .bottom), .init(garmentID: shoes.id, role: .footwear)
        ])
        #expect(layout.left.map(\.id) == [tee.id, pants.id])
        #expect(layout.right.map(\.id) == [layer.id, shoes.id])
    }
}
