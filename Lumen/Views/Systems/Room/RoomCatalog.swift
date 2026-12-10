import SwiftUI

/// The three rooms. `walls` are the node groups that fade when they would
/// block the camera; `reveals` are the nodes shown once their task is earned.
enum RoomScene: CaseIterable, Identifiable {
    case bedroom, livingRoom, kitchen

    var id: String { assetName }

    var assetName: String {
        switch self {
        case .bedroom: "Bedroom"
        case .livingRoom: "LivingRoom"
        case .kitchen: "Kitchen"
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .bedroom: "Bedroom"
        case .livingRoom: "Living Room"
        case .kitchen: "Kitchen"
        }
    }

    var symbol: String {
        switch self {
        case .bedroom: "bed.double"
        case .livingRoom: "sofa"
        case .kitchen: "frying.pan"
        }
    }

    var tabTint: Color {
        switch self {
        case .bedroom: .blue.opacity(0.3)
        case .livingRoom: .red.opacity(0.25)
        case .kitchen: .yellow.opacity(0.25)
        }
    }

    var walls: [[String]] {
        switch self {
        case .bedroom: [
            ["Wall1", "Door", "Target"],
            ["Wall2", "DeskWindow", "Painting"],
            ["Wall3", "BedWindow"],
            ["Wall4", "Shelves", "Wardrobe"],
        ]
        case .livingRoom: [
            ["LivingroomWall1", "BedroomDoor", "DisplayShelf"],
            ["LivingroomWall2", "DeskWindow", "TV"],
            ["LivingroomWall3", "MainDoor", "Clock"],
            ["LivingroomWall4", "KitchenDoor_001", "WallMask"],
        ]
        case .kitchen: [
            ["KitchenWall1", "Chimney"],
            ["KitchenWall2", "KitchenDoor", "Fridge"],
            ["KitchenWall3"],
            ["KitchenWall4", "KitchenWindow"],
        ]
        }
    }

    var reveals: [(task: CollectionTask.ID, nodes: [String])] {
        switch self {
        case .bedroom: [
            (.init("self.clothes"), ["Wardrobe"]),
            (.init("self.water"), ["SideTable", "Bottle"]),
            (.init("self.ritual"), ["Mirror"]),
            (.init("space.surface"), ["Rug"]),
            (.init("space.bed"), ["Modern_Bed"]),
            (.init("space.windows"), ["Painting"]),
            (.init("space.beauty"), ["Lamp"]),
            (.init("growth.reading"), ["Books"]),
            (.init("growth.practice"), ["Target"]),
            (.init("growth.idea"), ["Diary"]),
            (.init("growth.making"), ["Tool_box_Cube_026"]),
            (.init("joy.beauty"), ["PottedPlant"]),
        ]
        case .livingRoom: [
            (.init("self.walk"), ["ConverseShoes", "SneakerShoes"]),
            (.init("self.stretch"), ["Dumbell", "Dumbell_001", "Dumbell_002", "Dumbell_003"]),
            (.init("space.belongings"), ["LaundryBasket"]),
            (.init("connection.photo"), ["FilmCamera", "InstantCamera", "DigitalCamera"]),
            (.init("connection.appreciation"), ["PaperStack"]),
            (.init("connection.call"), ["PhoneTable"]),
            (.init("connection.favor"), ["Trophy"]),
            (.init("connection.presence"), ["Clock"]),
            (.init("growth.learning"), ["PottedPlant2"]),
            (.init("joy.music"), ["VinylCorner"]),
            (.init("joy.hobby"), ["Easel"]),
            (.init("joy.silly"), ["WallMask"]),
            (.init("joy.laughter"), ["TV"]),
        ]
        case .kitchen: [
            (.init("kitchen.breakfast"), ["Toaster"]),
            (.init("kitchen.snack"), ["Fridge"]),
            (.init("kitchen.recipe"), ["Stove", "Chimney"]),
            (.init("kitchen.drink"), ["CoffeeMachine"]),
            (.init("kitchen.memory"), ["Cabinet"]),
        ]
        }
    }
}
