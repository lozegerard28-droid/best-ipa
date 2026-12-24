//
//  QHMDecoyView.swift — sidequest LQHM-X variante : leurre = l'app Quart d'Heure
//  Maths COMME VUE INTÉGRÉE (zéro lancement d'invité — le lancement échouait :
//  « L'app n'a pas pu être lancée »). Même mécanisme que le leurre de Note's :
//  gate .decoyNotes → vue → code dans la barre de recherche → unlockFromDecoy().
//
import SwiftUI

struct QHMDecoyView: View {
    var body: some View {
        ContentView()
            .onAppear {
                DriftLQHM.demandeConteneur = {
                    NotesSecurityManager.shared.unlockFromDecoy()
                }
            }
    }
}
